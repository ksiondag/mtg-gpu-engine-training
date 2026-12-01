"""Self-play training: collect a window of games on the GPU, then update.

Each window follows the Ataraxos reference:

1. The setup policy drafts and builds new decks (:mod:`mtgai.learner.setup`).
2. 64 games run side by side in the GPU engine. Finished games restart at
   once from two independently drawn decks of the same format. The gameplay
   policy samples every decision; the engine keeps a history handle for each.
3. After 64 decision rounds, each seat's decisions get TD(lambda) returns and
   GAE advantages, bootstrapping from the latest value when a game is still
   running. Decisions with the smallest advantages are filtered out, and the
   gameplay policy takes one pass of minibatch updates.
4. Decks with completed games train the setup policy for five passes.

Games that fail in the engine are not outcomes: their earlier decisions keep
bootstrapped targets, decks get no credit, and the engine's record of the
game is saved under ``incidents/`` for repair. Games that reach the draw
limit are cut off the same way, without a record.
"""

from dataclasses import asdict, dataclass
import hashlib
import json
from pathlib import Path
import time

import torch

from mtgai.learner.catalog import catalog as load_catalog
from mtgai.learner.ema import EMA
from mtgai.learner.frames import model_inputs, structured_prior, validate_frame
from mtgai.learner.graphs import LearnerGraphs
from mtgai.learner.history import History
from mtgai.learner.losses import Schedule, damped_loss
from mtgai.learner.models import ModelConfig, PolicyValue, SetupPolicy
from mtgai.learner.setup import DeckPool, SetupFactory

CHECKPOINT_SCHEMA = "mtg-gpu-engine-training-checkpoint-v1"
SEMANTIC_KEYS = (
    "decision_kind",
    "decision_ids",
    "semantic_decisions",
    "component_counts",
)


@dataclass
class TrainingConfig:
    seed: int = 2
    batch: int = 64
    window_rounds: int = 64
    history_capacity: int = 4352
    setup_pairs: int = 4
    minibatch_size: int = 64
    max_decisions: int = 4000
    gameplay_draw_limit: int = 70
    command_capacity: int = 16384
    deck_capacity: int = 64
    setup_width: int = 512
    setup_layers: int = 4
    setup_heads: int = 8
    gameplay_width: int = 384
    gameplay_layers: int = 8
    gameplay_heads: int = 8
    precision: str = "bfloat16"
    graphs: bool = True

    def __post_init__(self):
        if self.history_capacity < self.batch * (self.window_rounds + 4):
            raise ValueError("History capacity must cover batch * (window_rounds + 4)")


def atomic_json(path, value):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    pending = path.with_suffix(path.suffix + ".pending")
    pending.write_text(json.dumps(value, indent=2, sort_keys=True))
    pending.replace(path)


def draw_limited(frame, limit):
    """Games where a player has drawn ``limit`` cards and that are still going."""
    return (frame["gameplay_draw_counts"] >= limit).any(-1) & (frame["status"] < 2)


class Trainer:
    def __init__(self, output, config=None, *, engine_module=None):
        self.config = config or TrainingConfig()
        c = self.config
        self.output = Path(output).resolve()
        self.output.mkdir(parents=True, exist_ok=True)
        self.device = torch.device("cuda")
        if engine_module is None:
            from mtgai.rules import training as engine_module
        self.engine_module = engine_module
        self.catalog = load_catalog()
        torch.manual_seed(c.seed)
        self.generator = torch.Generator(device=self.device).manual_seed(c.seed)
        self.graphs = LearnerGraphs() if c.graphs else None
        self.gameplay = PolicyValue(
            self.catalog,
            config=ModelConfig(c.gameplay_width, c.gameplay_heads, c.gameplay_layers),
            precision=c.precision,
        ).to(self.device)
        self.setup = SetupPolicy(
            self.catalog,
            config=ModelConfig(c.setup_width, c.setup_heads, c.setup_layers),
            capacity=c.deck_capacity,
            precision=c.precision,
        ).to(self.device)
        self.gameplay_optimizer = torch.optim.Adam(self.gameplay.parameters(), lr=1e-4)
        self.setup_optimizer = torch.optim.Adam(self.setup.parameters(), lr=5e-5)
        self.gameplay_ema = EMA(self.gameplay)
        self.setup_ema = EMA(self.setup)
        self.schedule = Schedule()
        self.factory = SetupFactory(self.catalog, graphs=self.graphs)
        self.decks = DeckPool()
        self.history = History(c.history_capacity)
        self.counters = dict(
            iteration=0,
            setup_iteration=0,
            next_seed=c.seed,
            next_episode_id=0,
            gameplay_version=0,
            setup_version=0,
            gameplay_updates=0,
            setup_updates=0,
            decisions=0,
            completed_games=0,
            failed_games=0,
            draw_limited_games=0,
        )
        self.rows = {
            name: torch.zeros(c.batch, device=self.device, dtype=torch.long)
            for name in ("logical", "left", "right", "format", "decisions", "seed")
        }
        self.bank_ids = torch.empty(0, device=self.device, dtype=torch.long)
        self.bank_generations = []
        self.engine = None
        self.window_results = dict(
            sealed_decided=0, sealed_drawn=0, draft_decided=0, draft_drawn=0
        )

    # Learned state -----------------------------------------------------------

    def load_learned_state(self, path):
        """Weights, Adam, EMA, schedule counters and RNG from a checkpoint.

        Games, decks and decision history start fresh.
        """
        value = torch.load(path, map_location=self.device, weights_only=False)
        for kind in ("gameplay", "setup"):
            getattr(self, kind).load_state_dict(value[kind])
            getattr(self, kind + "_optimizer").load_state_dict(
                value[kind + "_optimizer"]
            )
            getattr(self, kind + "_ema").load_state_dict(value[kind + "_ema"])
        for key in self.counters:
            if key in value["counters"]:
                self.counters[key] = value["counters"][key]
        self.restore_rng(value)

    def restore_rng(self, value):
        self.generator.set_state(value["generator"].cpu())
        torch.set_rng_state(value["torch_rng"].cpu())
        torch.cuda.set_rng_state_all([v.cpu() for v in value["cuda_rng"]])

    def checkpoint(self):
        path = self.output / f"checkpoint-{self.counters['iteration']}.pt"
        value = dict(
            schema=CHECKPOINT_SCHEMA,
            config=asdict(self.config),
            counters=self.counters,
            gameplay=self.gameplay.state_dict(),
            setup=self.setup.state_dict(),
            gameplay_ema=self.gameplay_ema.state_dict(),
            setup_ema=self.setup_ema.state_dict(),
            gameplay_optimizer=self.gameplay_optimizer.state_dict(),
            setup_optimizer=self.setup_optimizer.state_dict(),
            decks=self.decks.state_dict(),
            history=self.history.state_dict(),
            rows=self.rows,
            bank_ids=self.bank_ids,
            bank_generations=self.bank_generations,
            engine=self.engine.training_state_dict(),
            generator=self.generator.get_state(),
            torch_rng=torch.get_rng_state(),
            cuda_rng=torch.cuda.get_rng_state_all(),
        )
        pending = path.with_suffix(".pending")
        torch.save(value, pending)
        pending.replace(path)
        return path

    def resume(self, path):
        """Continue exactly: learned state, decks, running games and history."""
        value = torch.load(path, map_location=self.device, weights_only=False)
        if value["schema"] != CHECKPOINT_SCHEMA or value["config"] != asdict(
            self.config
        ):
            raise ValueError("Checkpoint schema or configuration differs")
        self.load_learned_state(path)
        self.counters = dict(value["counters"])
        self.decks.load_state_dict(value["decks"])
        self.history.load_state_dict(value["history"])
        self.rows = {k: v.to(self.device).clone() for k, v in value["rows"].items()}
        self.bank_ids = value["bank_ids"].to(self.device).clone()
        self.bank_generations = list(value["bank_generations"])
        self.engine.enable_resident(command_capacity=self.config.command_capacity)
        self.engine.load_training_state_dict(value["engine"])
        self.restore_rng(value)

    # Engine and decks ----------------------------------------------------------

    def start_engine(self):
        c = self.config
        basics = list(self.catalog.basic_ids.values()) * 8
        self.engine = self.engine_module.GpuTrainingBatch(
            [[basics, basics] for _ in range(c.batch)],
            seeds=[1] * c.batch,
            catalog_path=str(self.engine_module.CATALOG),
            device="cuda",
        )
        self.engine.enable_history(c.history_capacity)

    def seed(self):
        value = self.counters["next_seed"]
        self.counters["next_seed"] += 1
        return value

    def live_pairs(self):
        known = self.decks.registry
        pairs = torch.stack((self.rows["left"], self.rows["right"]), 1).tolist()
        return [pair for pair in pairs if pair[0] in known]

    def new_decks(self):
        """Build this window's decks and install them in the engine."""
        self.engine.enable_resident(command_capacity=self.config.command_capacity)
        live = self.live_pairs()
        self.decks.generate(
            self.factory,
            self.setup,
            self.counters["setup_version"],
            self.seed,
            self.generator,
            pairs=self.config.setup_pairs,
            capacity=self.engine.max_deck_size,
        )
        self.decks.begin_window(live)
        decks = [self.decks.registry[i]["deck"] for i in self.decks.available]
        cards = torch.tensor(
            [deck["main"] + [0] * (64 - len(deck["main"])) for deck in decks],
            dtype=torch.long,
            device=self.device,
        )
        lengths = torch.tensor(
            [len(deck["main"]) for deck in decks], dtype=torch.long, device=self.device
        )
        width = max(len(deck["sideboard"]) for deck in decks)
        unused = torch.zeros((len(decks), width), dtype=torch.long, device=self.device)
        for index, deck in enumerate(decks):
            unused[index, : len(deck["sideboard"])] = torch.tensor(
                deck["sideboard"], dtype=torch.long
            )
        unused_lengths = torch.tensor(
            [len(deck["sideboard"]) for deck in decks],
            dtype=torch.long,
            device=self.device,
        )
        generation = self.engine.install_individual_deck_bank(
            cards,
            lengths,
            replace=bool(len(self.bank_ids)),
            unused_printings=unused,
            unused_lengths=unused_lengths,
        )
        self.bank_generations.append(generation)
        self.bank_ids = torch.tensor(
            self.decks.available, dtype=torch.long, device=self.device
        )

    def start_games(self, mask):
        """Reset the masked rows with two new decks each and fresh chance seeds."""
        c = self.config
        selected = mask.nonzero().flatten()
        n = len(selected)
        choices, formats = self.decks.sample_indices(n, self.generator, self.device)
        indices = torch.zeros((c.batch, 2), device=self.device, dtype=torch.long)
        indices[selected] = choices
        seeds = torch.zeros(c.batch, device=self.device, dtype=torch.long)
        seeds[selected] = (
            torch.arange(n, device=self.device) + self.counters["next_seed"]
        )
        self.counters["next_seed"] += n
        self.engine.reset_from_individual_bank(indices, seeds, mask)
        self.rows["left"][selected] = self.bank_ids[choices[:, 0]]
        self.rows["right"][selected] = self.bank_ids[choices[:, 1]]
        self.rows["logical"][selected] = (
            torch.arange(n, device=self.device) + self.counters["next_episode_id"]
        )
        self.counters["next_episode_id"] += n
        self.rows["format"][selected] = formats
        self.rows["seed"][selected] = seeds[selected]
        self.rows["decisions"][selected] = 0

    def release_old_banks(self):
        retained = []
        for generation in self.bank_generations[:-1]:
            try:
                self.engine.release_deck_bank(generation)
            except RuntimeError as error:
                if "referenced" not in str(error):
                    raise
                retained.append(generation)
        self.bank_generations = retained + self.bank_generations[-1:]

    # Collection ----------------------------------------------------------------

    def observe(self):
        frame = self.engine.observe()
        if not all(key in frame for key in SEMANTIC_KEYS):
            raise RuntimeError("Engine lacks semantic decision metadata")
        ids = self.gameplay.printing_ids
        if self.graphs:
            return self.graphs.observe(frame, ids)
        return validate_frame(frame, isolate=True, printing_ids=ids)

    def track_decisions(self, frame, previous):
        """Count semantic decisions; a count that goes backwards is an engine error."""
        current = torch.stack((frame["semantic_decisions"], frame["component_counts"]))
        delta = current - previous
        bad = (delta < 0).any(0)
        frame = dict(
            frame,
            status=torch.where(bad, 3, frame["status"]),
            errors=torch.where(bad, -1010, frame["errors"]),
        )
        self.decision_count += torch.where(bad[None], 0, delta)[0].sum()
        self.rows["decisions"].copy_(current[0])
        return frame, current.clone()

    def collect_window(self):
        c = self.config
        self.gameplay.eval()
        self.decision_count = torch.zeros((), device=self.device, dtype=torch.long)
        frame = self.engine.observe()
        counts = torch.stack(
            (frame["semantic_decisions"], frame["component_counts"])
        ).clone()
        rounds = 0
        while rounds < c.window_rounds:
            for _ in range(c.max_decisions):
                self.engine.advance(64)
                frame, counts = self.track_decisions(self.observe(), counts)
                limited = draw_limited(frame, c.gameplay_draw_limit)
                if ((frame["status"] != 0) | limited).any():
                    break
            else:
                raise RuntimeError("Games stalled in automatic transitions")
            ready = (frame["status"] == 1) & ~limited
            selected = ready.nonzero().flatten()
            if len(selected):
                frame, counts, limited = self.decide(frame, ready, selected, counts)
            ended = (
                (frame["status"] >= 2)
                | limited
                | ((self.rows["decisions"] >= c.max_decisions) & (frame["status"] != 2))
            )
            if ended.any():
                self.finish_games(frame, ended, limited)
                self.start_games(ended)
                frame = self.engine.observe()
                counts = torch.stack(
                    (frame["semantic_decisions"], frame["component_counts"])
                ).clone()
            rounds += 1 if len(selected) else 0
        self.counters["decisions"] += int(self.decision_count)

    def decide(self, frame, ready, selected, counts):
        """Sample the gameplay policy for every waiting game and apply it."""
        subset = {k: v[selected] for k, v in frame.items()}
        subset["context"][:, 15] = self.rows["format"][selected]
        with torch.no_grad():
            inputs = model_inputs(subset)
            prediction = (
                self.graphs.inference_forward(self.gameplay, inputs, validated=True)
                if self.graphs
                else self.gameplay(**inputs)
            )
            actions = torch.multinomial(
                prediction["log_probs"].exp() * subset["candidate_mask"],
                1,
                generator=self.generator,
            ).squeeze(-1)
        handles = self.engine.capture_history_mask(ready)
        self.history.append(
            handles[selected],
            actions,
            prediction["log_probs"],
            prediction["outcome"],
            self.rows["logical"][selected],
            frame["seats"][selected],
            self.counters["gameplay_version"],
            self.rows["format"][selected],
            decision_ids=frame["decision_ids"][selected],
            decision_kinds=frame["decision_kind"][selected],
        )
        full = torch.full(
            (self.config.batch,), -1, device=self.device, dtype=torch.long
        )
        full[selected] = actions
        # A multi-part declaration (combat, payment...) must move its cursor on.
        building = ready & (frame["decision_kind"] != 0)
        before_ids = frame["decision_ids"].clone()
        before_cursor = (
            frame["candidate_features"][:, :, 13]
            .gather(1, full.clamp_min(0)[:, None])
            .squeeze(1)
            .clone()
        )
        self.engine.step_selected(full, ready)
        frame, counts = self.track_decisions(self.observe(), counts)
        same = (
            building
            & (frame["status"] == 1)
            & (frame["decision_kind"] != 0)
            & (frame["decision_ids"] == before_ids)
        )
        first = frame["candidate_mask"].long().argmax(-1)
        cursor = (
            frame["candidate_features"][:, :, 13].gather(1, first[:, None]).squeeze(1)
        )
        stuck = same & (cursor != before_cursor + 1)
        frame = dict(
            frame,
            status=torch.where(stuck, 3, frame["status"]),
            errors=torch.where(stuck, -1013, frame["errors"]),
        )
        return frame, counts, draw_limited(frame, self.config.gameplay_draw_limit)

    def finish_games(self, frame, ended, limited):
        """Credit completed games; record engine failures; cut off the rest."""
        c = self.config
        native = self.engine.observe()["status"]
        failed_mask = ended & (native == 3)
        failed = {}
        if failed_mask.any():
            for record in self.engine.export_resident_incidents(
                failed_mask, recycle=True
            ):
                failed[int(record["row"])] = record
        rows = ended.nonzero().flatten()
        compact = torch.stack(
            (
                rows,
                self.rows["logical"][rows],
                self.rows["left"][rows],
                self.rows["right"][rows],
                self.rows["format"][rows],
                self.rows["decisions"][rows],
                frame["status"][rows],
                frame["errors"][rows],
                frame["rewards"][rows, 0].long(),
                frame["rewards"][rows, 1].long(),
                limited[rows].long(),
            ),
            1,
        ).tolist()
        completed, completed_rewards, cut = [], [], []
        for (
            row,
            logical,
            left,
            right,
            draft,
            decisions,
            status,
            error,
            r0,
            r1,
            at_limit,
        ) in compact:
            if status == 2:
                self.decks.complete([left, right], [r0, r1], episode=logical)
                completed.append(logical)
                completed_rewards.append([r0, r1])
                self.counters["completed_games"] += 1
                result = "drawn" if r0 == 0 else "decided"
                self.window_results[("draft_" if draft else "sealed_") + result] += 1
                continue
            cut.append(logical)
            if at_limit:
                self.counters["draw_limited_games"] += 1
                continue
            self.counters["failed_games"] += 1
            reason = (
                "decision_cap"
                if decisions >= c.max_decisions and status != 3
                else f"engine_error_{error}"
            )
            record = failed.get(row)
            if record is None:
                record = self.engine.export_resident_incidents(
                    torch.arange(c.batch, device=self.device) == row
                )[0]
            if error < 0:
                record = dict(
                    record,
                    boundary_validation=dict(
                        error=error,
                        frame={k: v[row].cpu().tolist() for k, v in frame.items()},
                    ),
                )
            self.save_incident(record, reason)
        if completed:
            self.history.close(completed, completed_rewards)
        if cut:
            self.history.close(cut)

    def save_incident(self, record, reason):
        payload = dict(reason=reason, incident=record, created=time.time())
        raw = json.dumps(payload, sort_keys=True).encode()
        atomic_json(
            self.output / "incidents" / (hashlib.sha256(raw).hexdigest() + ".json"),
            payload,
        )

    # Updates -------------------------------------------------------------------

    def step(self, kind, batch, iteration):
        model = getattr(self, kind)
        optimizer = getattr(self, kind + "_optimizer")
        setup = kind == "setup"
        model.train()
        optimizer.param_groups[0]["lr"] = self.schedule.at(iteration)[
            "setup_lr" if setup else "move_lr"
        ]
        measured = None
        if self.graphs:
            measured = self.graphs.train_batch(
                model,
                batch,
                setup=setup,
                schedule=self.schedule,
                iteration=iteration,
                optimizer=optimizer,
                prefiltered=True,
            )
        if measured is None:
            prediction = model(**model_inputs(batch))
            loss, _ = damped_loss(
                prediction,
                batch,
                setup=setup,
                schedule=self.schedule,
                decisions=iteration,
            )
            if loss is None:
                return
            if not torch.isfinite(loss):
                raise ValueError("Nonfinite " + kind + " loss")
            optimizer.zero_grad(set_to_none=True)
            loss.backward()
            torch.nn.utils.clip_grad_norm_(
                model.parameters(),
                self.schedule.setup_grad_norm
                if setup
                else self.schedule.move_grad_norm,
                error_if_nonfinite=True,
            )
            optimizer.step()
        self.counters[kind + "_updates"] += 1
        self.counters[kind + "_version"] += 1

    def train_gameplay(self):
        c = self.config
        iteration = self.counters["iteration"]
        data = self.history.prepare(self.schedule)
        updates = self.counters["gameplay_updates"]
        if data is not None:
            eligible = len(data["slots"])
            order = torch.randperm(
                eligible, device=self.device, generator=self.generator
            )
            for offset in range(0, eligible, c.minibatch_size):
                positions = order[offset : offset + c.minibatch_size]
                positions = positions[data["training_mask"][positions]]
                if not len(positions):
                    continue
                slots = data["slots"][positions]
                rebuilt = self.engine.historical_observe_masked(
                    self.history.handles[slots],
                    torch.ones(len(slots), device=self.device, dtype=torch.bool),
                )
                if (
                    not rebuilt["history_valid"].all()
                    or rebuilt["history_errors"].any()
                ):
                    raise ValueError("Historical observation failed")
                frame = validate_frame(rebuilt, printing_ids=self.gameplay.printing_ids)
                frame["context"][:, 15] = self.history.formats[slots]
                batch = model_inputs(frame)
                prior = structured_prior(
                    frame["families"], frame["sources"], frame["candidate_mask"]
                )
                batch.update(
                    actions=self.history.actions[slots],
                    log_probs=self.history.log_probs[slots],
                    prior_log_probs=prior.clamp_min(1e-9).log(),
                    values=self.history.values[slots],
                    returns=data["returns"][positions],
                    advantages=data["advantages"][positions],
                    training_mask=torch.ones(
                        len(slots), device=self.device, dtype=torch.bool
                    ),
                    policy_versions=self.history.versions[slots],
                    episode_ids=self.history.episodes[slots],
                    decision_kinds=self.history.decision_kinds[slots],
                    terminal_targets=self.history.closed[slots] == 1,
                )
                if (
                    not batch["candidate_mask"]
                    .gather(1, batch["actions"][:, None])
                    .all()
                ):
                    raise ValueError("A recorded action is not legal in its history")
                self.step("gameplay", batch, iteration)
            if self.counters["gameplay_updates"] > updates:
                self.gameplay_ema.update(self.gameplay)
        handles = self.history.release()
        if len(handles):
            self.engine.release_history_mask(
                handles, torch.ones(len(handles), device=self.device, dtype=torch.bool)
            )
        return dict(
            eligible=0 if data is None else len(data["slots"]),
            kept=0 if data is None else int(data["training_mask"].sum()),
            gameplay_updates=self.counters["gameplay_updates"] - updates,
        )

    def train_setup(self):
        c = self.config
        iteration = self.counters["setup_iteration"]
        population, decks = self.decks.targets(self.schedule, iteration)
        updates = self.counters["setup_updates"]
        for _ in range(5 if population is not None else 0):
            n = len(population["actions"])
            order = torch.randperm(n, device=self.device, generator=self.generator)
            for offset in range(0, n, c.minibatch_size):
                indices = order[offset : offset + c.minibatch_size]
                self.step(
                    "setup",
                    {k: v[indices] for k, v in population.items()},
                    iteration,
                )
        self.setup_ema.update(self.setup)
        return dict(
            credited_decks=decks,
            completed_games=self.decks.completed_games,
            setup_updates=self.counters["setup_updates"] - updates,
        )

    # Loop ----------------------------------------------------------------------

    def start(self, resume=None, learned_state=None):
        self.start_engine()
        if resume:
            self.resume(resume)
            return
        if learned_state:
            self.load_learned_state(learned_state)
        self.new_decks()
        self.start_games(
            torch.ones(self.config.batch, device=self.device, dtype=torch.bool)
        )

    def run_window(self, *, new_decks=True):
        """Build decks (unless just started), collect, update; append a metrics line.

        ``windows.jsonl`` gets one record per window: phase seconds, decisions
        per second, game outcomes and peak GPU memory. It adds no GPU
        synchronization beyond what the window already does.
        """
        torch.cuda.reset_peak_memory_stats(self.device)
        before = dict(self.counters)
        phases = {}
        started = time.perf_counter()

        def phase(name, work):
            tick = time.perf_counter()
            result = work()
            phases[name] = time.perf_counter() - tick
            return result

        if new_decks:
            phase("deck_building", self.new_decks)
        phase("collection", self.collect_window)
        report = dict(iteration=self.counters["iteration"])
        report.update(phase("gameplay_update", self.train_gameplay))
        report.update(phase("setup_update", self.train_setup))
        self.release_old_banks()
        self.counters["iteration"] += 1
        self.counters["setup_iteration"] += 1
        seconds = time.perf_counter() - started
        decisions = self.counters["decisions"] - before["decisions"]
        report.update(
            seconds=seconds,
            phase_seconds=phases,
            decisions=decisions,
            decisions_per_second=decisions / seconds,
            collection_decisions_per_second=decisions / max(phases["collection"], 1e-9),
            games={
                name: self.counters[key] - before[key]
                for name, key in (
                    ("completed", "completed_games"),
                    ("failed", "failed_games"),
                    ("draw_limited", "draw_limited_games"),
                )
            },
            completed_results=self.window_results,
            peak_gpu_allocated_bytes=torch.cuda.max_memory_allocated(self.device),
            peak_gpu_reserved_bytes=torch.cuda.max_memory_reserved(self.device),
            counters=dict(self.counters),
        )
        self.window_results = dict.fromkeys(self.window_results, 0)
        with (self.output / "windows.jsonl").open("a") as stream:
            stream.write(json.dumps(report, sort_keys=True) + "\n")
        return report

    def run(
        self,
        windows=None,
        *,
        checkpoint_every=1,
        max_seconds=None,
        stop=None,
        events=None,
        **start,
    ):
        """Run up to ``windows`` windows (no limit when None); ends with a checkpoint.

        ``stop()`` is checked before each window, so a stop takes effect after
        the window in progress. ``events(name, value)`` hears ``ready`` once
        games are running, ``window`` with each window's report and
        ``checkpoint`` with each checkpoint path.
        """

        def emit(name, value):
            if events is not None:
                events(name, value)

        self.start(**start)
        emit("ready", dict(counters=dict(self.counters), games=self.config.batch))
        started = time.perf_counter()
        index = 0
        while windows is None or index < windows:
            if stop is not None and stop():
                break
            if (
                index
                and max_seconds is not None
                and time.perf_counter() - started >= max_seconds
            ):
                break
            # A fresh start built its first decks already; a resume did not.
            emit(
                "window", self.run_window(new_decks=bool(index or start.get("resume")))
            )
            index += 1
            if self.counters["iteration"] % checkpoint_every == 0:
                emit("checkpoint", self.checkpoint())
        path = self.output / f"checkpoint-{self.counters['iteration']}.pt"
        if not path.exists():
            path = self.checkpoint()
            emit("checkpoint", path)
        return path
