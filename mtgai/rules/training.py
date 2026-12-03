"""The engine as the learner drives it: ``GpuTrainingBatch``.

A fixed set of games lives on the GPU. ``observe()`` returns, for every game,
the model's inputs and the legal candidate decisions; ``step_selected()``
applies the chosen candidates and ``advance()`` runs the rules until each
game waits for a decision again. Decks come from banks installed between
windows; finished games restart from them. Decisions the policy layer does
not support yet end the game as an engine error (status 3), never as a
result. Rules legality is decided on the GPU, not here.
"""

from copy import deepcopy
from functools import lru_cache
import hashlib
import json
from pathlib import Path

from mtgai.cards import CARD_DIRECTORY, load_set
from mtgai.rules import policy_schema as p
from mtgai.rules import schema as a
from mtgai.rules.chance_seeds import SEED_SCHEMA, validate_seeds
from mtgai.rules.policy_resident import ReferencedBankError, ResidentGames
from mtgai.rules.positions import normalize_unused_pool_rows
from mtgai.rules.training_journal import RNG_SCHEMA, InputJournal
from mtgai.rules.training_journal import SCHEMA as JOURNAL_SCHEMA

TRAINING_BACKEND = "rules-compiled"
# Learner protocol contracts, distinct from native storage/rule completeness.
TRAINING_API_VERSION = 1
SEMANTIC_COMBAT_ABI = 1
COMBAT_PROJECTION_ABI = 2
INDEPENDENT_DECK_BANK_VERSION = 1
CATALOG = CARD_DIRECTORY / "fra.json"


@lru_cache(maxsize=4)
def _native_module(device):
    from mtgai.rules.engine_source import module

    return module(device)


def _device_index(device):
    """GPU index, or None for the CPU."""
    return device.index if device.type == "cuda" else None


@lru_cache(maxsize=2)
def _manifest(device="cuda"):
    import torch

    requested = torch.device(device)
    if requested.type == "cuda" and requested.index is None:
        requested = torch.device("cuda", torch.cuda.current_device())
    basic = [106526] * 40
    prototype = ResidentGames(
        [[basic, basic]],
        [1],
        native_module=_native_module(_device_index(requested)),
        device=requested,
    )
    try:
        identity = prototype.source_identity()
    finally:
        prototype.close()
    host = {
        name: hashlib.sha256(Path(__file__).with_name(name).read_bytes()).hexdigest()
        for name in ("training.py", "training_journal.py")
    }
    result = dict(
        schema="rules-training-interface-v1",
        api_version=TRAINING_API_VERSION,
        semantic_combat_abi=SEMANTIC_COMBAT_ABI,
        combat_projection_abi=COMBAT_PROJECTION_ABI,
        backend=TRAINING_BACKEND,
        source=identity,
        interface_host=host,
        catalog_sha256=hashlib.sha256(CATALOG.read_bytes()).hexdigest(),
        observation_version=1,
        semantic_combat_version=1,
        gameplay_draw_count_version=1,
        independent_deck_bank_version=INDEPENDENT_DECK_BANK_VERSION,
        rng_schema=RNG_SCHEMA,
        seed_schema=SEED_SCHEMA,
        resolution_projection=dict(
            version=1,
            mode="SURVEIL21",
            families="TOP32/GRAVE33",
            prefix_kind=p.LOOK_KIND,
            prefix="q12 already-chosen grave mask,q13 cursor,q14 amount,q15 group kind; zero before first component",
            commit="One native command/event group; no intermediate gameplay overwrite",
        ),
        scalar_projection=dict(
            version=p.SCALAR_PROJECTION_VERSION,
            mana_context=p.MODE["MANA_COLOR"],
            keyword_context=p.MODE["CHOOSE_SUBJECT_KEYWORD"],
            keyword_operands=dict(p.SCALAR_KEYWORD_OPERANDS),
            mana_prefix="q12 amount,q13 restriction,q14 red_bonus,q15 projection2; intentional new context",
            domain="Six derived native words; shared pure consumer preflight, keyword downstream effect capacity separate",
        ),
        ordinary_activation_projection=dict(
            version=1,
            scope="Printed battlefield zero-mana untargeted nonmana profiles admitted by native full preflight",
            operand="Exact native ability ID in handle; modelq6 ordinal among all printed profiles",
            bound="256 proposals/game; overflow explicit; granted and complex costs remain uncovered",
        ),
        resolution_choice_projection=dict(
            version=1,
            object="Native empower, mill-pick and controlled sacrifice domains; SELECT/optional DECLINE",
            may="Optional search/counter/APNAP contexts; ordinary CHOOSE_RESOLUTION",
            scope="Explicit native filter/program context; Aura linking and other contexts remain uncovered",
        ),
        damage_projection=dict(
            version=p.DAMAGE_PROJECTION_VERSION,
            prefix_kind=p.DAMAGE_KIND,
            scope="Simultaneous sources, 1..32 pending edges, source totals1..255; immediate two-edge menus retain kind0",
            readiness="Leased kind4/status0 advances bounded witness search without exposing a partial palette",
            prefix="q12 current-source reserved total,q13 cursor,q14 edges,q15 version; token feature 15 is 1 plus the simultaneously reserved amount",
            commit="One complete native ASSIGN_DAMAGE; no intermediate gameplay mutation",
        ),
        entry_legend_projection=dict(
            version=1,
            color="COLOR11/COLOR25 nativeWUBRG0..4 to model1..5",
            legend="LEGEND_KEEP66/SELECT5 current native members; no target protection or synthetic frame",
            lease="Actual request/chooser/subject lifetime and native stackless or real-frame context",
        ),
        effect_discard_projection=dict(
            version=1,
            mode="EFFECT_DISCARD18",
            families="DISCARD28/DECLINE6",
            source="DISCARD uses selected hand card; DECLINE uses actual effect origin with current visibility",
            commit="Native CHOOSE_OBJECT with exact request/chooser/frame and hand lifetime; no cleanup prefix",
        ),
        cast_target_projection=dict(
            version=1,
            mode="CAST_TARGET17",
            families="TARGET4/DECLINE6",
            source="Actual known hand source remains in hand until target selection; then native BEGIN/COMPLETE",
            prefix="Source/incarnation and boundary lease; no fictional preparing stack object or chosen target in model inputs",
        ),
        coverage="Partial ordinary primary-target/untargeted spell cast/payment, pending trigger modal choices, object/player targets and order, atomic one/two-card surveil, Pass/land, London, cleanup/effect discard, pre-entry color/legend keep, conditional combat and bounded damage; other native choices fail explicitly",
    )
    result["sha256"] = hashlib.sha256(
        json.dumps(result, sort_keys=True).encode()
    ).hexdigest()
    return result


def source_manifest(device="cuda"):
    return deepcopy(_manifest(device))


class GpuTrainingBatch:
    max_deck_size = 64

    def __init__(
        self,
        decks,
        *,
        seeds,
        catalog_path,
        device="cuda",
        unused_pools=None,
        _initial_reset=True,
    ):
        import torch

        seeds = validate_seeds(seeds)
        requested = torch.device(device)
        if requested.type not in ("cuda", "cpu") or (
            hashlib.sha256(Path(catalog_path).read_bytes()).digest()
            != hashlib.sha256(CATALOG.read_bytes()).digest()
        ):
            raise ValueError("A CUDA or CPU device and the FRA card data are required")
        if requested.type == "cuda" and requested.index is None:
            requested = torch.device("cuda", torch.cuda.current_device())
        self.allowed = set(load_set("FRA").cards)
        unused_pools = self._validate_setup(decks, unused_pools)
        self._manifest = source_manifest(str(requested))
        self.resident = ResidentGames(
            decks,
            seeds,
            unused_pools=unused_pools,
            native_module=_native_module(_device_index(requested)),
            _initial_reset=_initial_reset,
            device=requested,
        )
        if self.resident.source_identity() != self._manifest["source"]:
            raise ValueError("Loaded engine and card tables differ from the manifest")
        self.device, self.batch = self.resident.device, self.resident.batch
        self._journal = None
        # The constructor bank owns initial rows; it is not a learner upload.
        self._deck_bank_installed = False
        supported = ("IDLE", "MATCH", "RESOLVE", "STABILIZE", "CLEANUP", "ZONE_RETURN")
        self._automatic_modes = torch.tensor(
            [a.MODE[name] for name in supported], dtype=torch.int32, device=self.device
        )

    @property
    def source_manifest(self):
        return deepcopy(self._manifest)

    def _validate_decks(self, decks):
        if any(
            len(pair) != 2
            or any(
                not 40 <= len(deck) <= 64
                or any(
                    type(card) is not int or card not in self.allowed for card in deck
                )
                for deck in pair
            )
            for pair in decks
        ):
            raise ValueError("Decks must be 40–64 cards from the FRA card data")

    def _validate_setup(self, decks, unused_pools):
        """Admit declared initial pools without deriving ownership or completeness."""
        self._validate_decks(decks)
        unused_pools = normalize_unused_pool_rows(unused_pools, len(decks))
        if unused_pools is None:
            return None
        if any(
            card not in self.allowed
            for pair in unused_pools
            if pair is not None
            for pool in pair
            if pool is not None
            for card in pool
        ):
            raise ValueError("Unused pool cards must come from the FRA card data")
        if any(
            1
            + sum(map(len, pair))
            + sum(len(pool) for pool in (pools or ()) if pool is not None)
            > p.PHYSICAL_CAPACITY
            for pair, pools in zip(decks, unused_pools, strict=True)
        ):
            raise ValueError(
                "Complete deck and unused pool exceed resident physical capacity"
            )
        return unused_pools

    def observe(self):
        import torch

        self._inputs()
        r = self.resident
        frame = r.observe()
        pending = (
            r.batch.headers[:, a.H["command"]]
            < r.batch.headers[:, a.H["command_count"]]
        )
        unsupported = (
            r.enabled
            & (frame["status"] == 0)
            & ~pending
            & ~r.bridge.damage.pending(r.bridge.meta, r.bridge.records)
            & ~torch.isin(r.batch.headers[:, a.H["mode"]], self._automatic_modes)
        )
        r.faults.masked_fill_(unsupported, 9014)
        frame["status"].masked_fill_(unsupported, 3)
        frame["errors"].masked_fill_(unsupported, 9014)
        frame["candidate_mask"] &= ~unsupported[:, None]
        return frame

    def enable_resident(self, command_capacity=16384, chance_budget=8):
        if chance_budget != 8:
            raise ValueError(
                "Separate chance budgeting is not implemented; native advance owns chance"
            )
        if self._journal is None:
            self._journal = InputJournal(self.resident, command_capacity)
        elif command_capacity != self._journal.capacity:
            if bool(self._journal.counts.any()):
                raise ValueError("Cannot replace a journal containing inputs")
            old = self._journal
            self._journal = InputJournal(self.resident, command_capacity)
            self._journal.requests.copy_(old.requests)
            self._journal.available.copy_(old.available)

    def _inputs(self):
        if self._journal is None:
            self.enable_resident()
        return self._journal

    def step_selected(self, indices, active_mask=None):
        import torch

        r = self.resident
        r._vector(indices, torch.int64, "selected indices")
        frame = self.observe()
        mask = frame["status"] == 1 if active_mask is None else active_mask
        r._vector(mask, torch.bool, "selected mask")
        journal = self._inputs()
        active = journal.preflight(mask & r.enabled & (r.faults == 0))
        r.step_selected(indices, active, observed=frame)
        journal.append(1, active, selected=indices, handles=frame["handles"])

    def advance(self, budget=64, *, chance_budget=None):
        if (
            type(budget) is not int
            or not 0 <= budget <= 4096
            or chance_budget is not None
        ):
            raise ValueError(
                "Bounded native work budget required; no separate chance budget"
            )
        r = self.resident
        frame = self.observe()
        journal = self._inputs()
        active = journal.preflight(r.enabled & (r.faults == 0) & (frame["status"] < 2))
        r.advance(budget)
        journal.append(2, active, budget=budget)

    def _validate_individual_setup(self, decks, pools):
        basic = [106526] * 40
        self._validate_setup(
            [[deck, basic] for deck in decks], [[pool, None] for pool in pools]
        )

    def install_individual_deck_bank(
        self,
        printings,
        lengths,
        replace=False,
        *,
        unused_printings=None,
        unused_lengths=None,
    ):
        from mtgai.rules.individual_bank import decode_upload

        if self._deck_bank_installed and not replace:
            raise ValueError("Use replace=True for a new learner bank generation")
        decks, pools = decode_upload(
            printings, lengths, self.device, unused_printings, unused_lengths
        )
        self._validate_individual_setup(decks, pools)
        identity = self.resident.install_individual_bank(
            decks, unused_pools=pools, replace=True
        )
        self._deck_bank_installed = True
        return identity

    def reset_from_individual_bank(self, bank_indices, seeds, mask, bank_id=None):
        self.resident.reset_from_individual_bank(
            bank_indices, seeds, mask, bank_id=bank_id
        )
        if self._journal is not None:
            self._journal.reset(mask & (self.resident.faults == 0))

    def enable_history(self, capacity):
        self._inputs()
        self.resident.enable_history(capacity)

    def capture_history_mask(self, mask):
        self.observe()
        return self.resident.capture_history_mask(mask)

    def historical_observe_masked(self, ids, mask):
        return self.resident.historical_observe_masked(ids, mask)

    def release_history_mask(self, ids, mask):
        return self.resident.release_history_mask(ids, mask)

    def release_deck_bank(self, identity):
        try:
            self.resident.release_bank(identity)
        except ReferencedBankError as error:
            # Existing learner defers referenced generations at window boundaries.
            # An unknown identity remains a separate caller error.
            raise RuntimeError(
                "Deck bank is still referenced by live rows or current bank"
            ) from error

    def export_resident_incidents(self, mask, *, recycle=False):
        import torch

        r, journal = self.resident, self._inputs()
        r._vector(mask, torch.bool, "incident mask")
        rows = mask.nonzero().flatten().cpu().tolist()
        frame = self.observe()
        if recycle and bool(
            (mask & ~((frame["status"] == 2) | (frame["status"] == 3))).any()
        ):
            raise ValueError("Only actual terminal/error prefixes may recycle")
        if bool((mask & ~journal.available).any()):
            raise ValueError("Prefix already recycled; reset before collecting")
        native = self.batch.snapshots(rows)
        result = []
        for row in rows:
            count = int(journal.counts[row])
            observation = {
                name: value[row].detach().cpu().tolist()
                for name, value in frame.items()
            }
            result.append(
                dict(
                    schema=1,
                    engine_backend=TRAINING_BACKEND,
                    journal_schema=JOURNAL_SCHEMA,
                    source_manifest=self.source_manifest,
                    row=row,
                    observation_version=1,
                    gameplay_draw_count_version=1,
                    gameplay_draw_counts=observation["gameplay_draw_counts"],
                    episode_id=int(r.bridge.episodes[row]),
                    initialization=dict(
                        **r.incident_initialization(row),
                        request_origin=int(journal.requests[row]),
                        episode_id=int(r.bridge.episodes[row]),
                        rng_schema=RNG_SCHEMA,
                        resolution_projection=dict(
                            version=1,
                            mode="SURVEIL21",
                            families="TOP32/GRAVE33",
                            prefix_kind=p.LOOK_KIND,
                            prefix="q12 already-chosen grave mask,q13 cursor,q14 amount,q15 group kind; zero before first component",
                            commit="One native command/event group; no intermediate gameplay overwrite",
                        ),
                    ),
                    failed_reset=r.incident_reset_attempt(row),
                    input_records=journal.records[row, :count].cpu().tolist(),
                    error=int(observation["errors"]),
                    observation=observation,
                    simulator_truth=native[row],
                    complete_current_prefix=True,
                    actual_ending=int(observation["status"]) in (2, 3),
                    scope="The game's start, every input given to the engine and its final state",
                )
            )
        if recycle:
            r.pause(mask)
            journal.available &= ~mask
        return result

    def training_state_dict(self):
        self.observe()
        return dict(
            schema="rules-training-state-v1",
            source_manifest=self.source_manifest,
            deck_bank_installed=self._deck_bank_installed,
            resident=self.resident.state_dict(),
            journal=None if self._journal is None else self._journal.state_dict(),
        )

    def load_training_state_dict(self, state):
        if (
            state.get("schema") != "rules-training-state-v1"
            or state.get("source_manifest") != self.source_manifest
        ):
            raise ValueError("Training checkpoint source differs")
        for bank in state["resident"]["banks"].values():
            if bank.get("kind") == "individual-v1":
                self._validate_individual_setup(bank["decks"], bank["unused_pools"])
            else:
                self._validate_setup(bank["decks"], bank.get("unused_pools"))
        journal = None
        if state["journal"] is not None:
            journal = InputJournal(self.resident, state["journal"]["capacity"])
            journal.load_state_dict(state["journal"])
        self.resident.load_state_dict(state["resident"])
        self._journal = journal
        self._deck_bank_installed = state["deck_bank_installed"]

    def memory_bytes(self):
        result = self.resident.memory_bytes()
        result["input_journal"] = (
            0 if self._journal is None else self._journal.memory_bytes()
        )
        result["frontier_modes"] = (
            self._automatic_modes.numel() * self._automatic_modes.element_size()
        )
        return result

    def close(self):
        self.resident.close()
