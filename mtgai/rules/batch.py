"""A batch of games running on the GPU rules engine.

``RulesBatch(positions)`` loads each position (see ``positions``) into GPU
tensors. Players and the host drive games with commands (``enqueue``) and
announcements (``stage_announcement``); ``advance`` runs the rules until
every game waits for a decision or uses its work budget. All rules run on
the GPU; the host only stages inputs and reads state.
"""

from functools import cache

from mtgai.rules import schema as abi
from mtgai.rules.card_abilities import PROGRAMS
from mtgai.rules.card_catalog import ability_templates, load_catalog
from mtgai.rules.choice_requests import object_choice_request
from mtgai.rules.policy_schema import ENTRY_ANSWER_ROW
from mtgai.rules.positions import load
from mtgai.rules.source_requirements import source_requirements
from mtgai.rules.spell_modes import load_spell_modes
from mtgai.rules.subtypes import printed_creature_types


@cache
def shared_tables():
    """Card tables shared by every game, as lists."""
    definitions, activations = load_catalog()
    return dict(
        definitions=definitions,
        activations=activations,
        spell_modes=load_spell_modes(),
        ability_templates=ability_templates(),
        search_definitions=search_definitions(definitions),
        public_colors=sorted(
            (row[abi.CARD["definition"]], row[abi.CARD["colors"]])
            for row in definitions
        ),
        programs=[list(row) for row in PROGRAMS],
        source_requirements=source_requirements(PROGRAMS),
    )


def search_definitions(definitions):
    """SEARCH_DEFINITION rows: what library searches can ask about a card."""
    from mtgai.cards import load_set
    from mtgai.rules.card_catalog import SET

    cards = load_set(SET)
    rows = []
    for row in definitions:
        card = cards.card(row[abi.CARD["definition"]])
        values = dict(
            definition=row[abi.CARD["definition"]],
            name_key=row[abi.CARD["name_key"]],
            basic_land=int(
                "Basic" in card.types.split() and "Land" in card.types.split()
            ),
            types=row[abi.CARD["types"]],
            colors=row[abi.CARD["colors"]],
            legendary=row[abi.CARD["legendary"]],
        )
        for word, value in enumerate(printed_creature_types(card.subtypes)):
            values[f"creature_types_{word}"] = value
        rows.append([values.get(name, 0) for name in abi.SEARCH_DEFINITION])
    return sorted(rows)


# Per-game tensors, their row width, and how many rows each game has.
# None means "one row per object slot".
PER_GAME = dict(
    headers=(len(abi.H), 0),
    objects=(len(abi.FIELDS), None),
    subscriptions=(len(abi.SUB), abi.SUBSCRIPTIONS),
    events=(len(abi.E), abi.EVENTS),
    pending=(len(abi.FRAME), abi.QUEUE),
    stack=(len(abi.FRAME), abi.QUEUE),
    mana=(abi.MANA_TYPE_COUNT, abi.PLAYER_COUNT),
    restricted_mana=(len(abi.RESTRICTED_MANA), abi.RESTRICTED_MANA_LOTS),
    stats=(len(abi.STAT), None),
    effects=(len(abi.EFFECT), abi.EFFECTS),
    combat=(len(abi.COMBAT), None),
    turn_objects=(len(abi.TURN_OBJECT), None),
    declarations=(abi.DECLARATION_WORDS, abi.DECLARATIONS),
    commands=(abi.COMMAND_WORDS, abi.COMMANDS),
    moves=(abi.MOVE_WORDS, abi.EVENTS),
    source_lki=(len(abi.SOURCE_FACT), abi.SOURCE_FACTS),
    look_state=(len(abi.LOOK_STATE), 0),
    action_permissions=(len(abi.ACTION), abi.PLAYER_COUNT),
    resolution_snapshot=(abi.SNAPSHOT_WORDS, 0),
    spell_copy_snapshots=(abi.SPELL_COPY_SNAPSHOT_WORDS, abi.SPELL_COPY_SNAPSHOTS),
    # Facts a recorded game supplies while replaying; unused in self-play.
    look_observations=(len(abi.LOOK_OBSERVATION), abi.LOOK_OBSERVATIONS),
    draw_observations=(len(abi.DRAW_OBSERVATION), abi.DRAW_OBSERVATIONS),
    action_observations=(len(abi.ACTION_OBSERVATION), abi.ACTION_OBSERVATIONS),
    public_move_observations=(len(abi.PUBLIC_MOVE), abi.PUBLIC_MOVE_OBSERVATIONS),
    search_observations=(len(abi.SEARCH_OBSERVATION), 1),
)
# Input queues the host appends to; they grow as needed.
INPUTS = dict(
    selections=len(abi.SELECTION),
    announcements=len(abi.ANNOUNCEMENT),
    payments=len(abi.PAYMENT_SOURCE),
    restricted_spends=len(abi.RESTRICTED_SPEND),
)


class RulesBatch:
    def __init__(
        self, positions, *, module=None, slots=None, tracing=False, device="cuda"
    ):
        """``device`` is "cuda" (the current GPU) or "cpu"."""
        import torch

        if not positions:
            raise ValueError("At least one position is required")
        self.torch = torch
        self.games = len(positions)
        self.tracing = tracing
        tables = shared_tables()
        cards = {row[abi.CARD["definition"]]: row for row in tables["definitions"]}
        self.slots = slots or max(len(position["objects"]) for position in positions)
        states = [load(position, cards, self.slots) for position in positions]
        self.device = torch.device(device)
        if self.device.type == "cuda" and self.device.index is None:
            self.device = torch.device("cuda", torch.cuda.current_device())
        if module is None:
            from mtgai.rules.engine_source import module as engine_module

            module = engine_module(
                self.device.index if self.device.type == "cuda" else None
            )
        self.module = module

        def device(rows):
            return torch.tensor(rows, dtype=torch.int32, device=self.device)

        for name, rows in tables.items():
            setattr(self, name, device(rows))
        self.spell_modes = self.spell_modes.reshape(-1, len(abi.SPELL_MODE))
        for name, (width, count) in PER_GAME.items():
            rows = self.slots if count is None else max(count, 1)
            shape = (self.games, width) if count == 0 else (self.games, rows, width)
            setattr(
                self, name, torch.zeros(shape, dtype=torch.int32, device=self.device)
            )
        for game, state in enumerate(states):
            for name, rows in state.items():
                tensor = getattr(self, name)
                if name == "headers":
                    tensor[game] = device(rows)
                elif rows:
                    tensor[game, : len(rows)] = device(rows)
        # Initial input-queue rows; staged_inputs grows them when needed.
        # Selections name objects (discards, choices), so one row per slot.
        # The policy layer answers entry choices in a second announcement row.
        capacities = dict(
            selections=self.slots,
            announcements=ENTRY_ANSWER_ROW + 1,
            payments=1,
            restricted_spends=1,
        )
        for name, width in INPUTS.items():
            shape = (self.games, capacities[name], width)
            setattr(
                self, name, torch.zeros(shape, dtype=torch.int32, device=self.device)
            )
        self.selection_capacity = capacities["selections"]
        self.announcement_capacity = capacities["announcements"]
        self.payment_capacity = capacities["payments"]
        self.restricted_spend_capacity = capacities["restricted_spends"]
        self.search_observation_capacity = 1
        self.public_move_observation_capacity = abi.PUBLIC_MOVE_OBSERVATIONS
        self.move_capacity = abi.EVENTS
        self.library_position_banks = 0
        self.library_positions = torch.zeros(
            (self.games, 0, self.slots, 2), dtype=torch.int32, device=self.device
        )
        self.look_history = torch.full(
            (self.games, abi.PLAYER_COUNT), -1, dtype=torch.int32, device=self.device
        )
        self.look_known = torch.zeros(
            (self.games, abi.PLAYER_COUNT), dtype=torch.int32, device=self.device
        )
        self.target_options = torch.zeros(
            (self.games, self.slots), dtype=torch.int32, device=self.device
        )
        self.work_budgets = torch.zeros(
            self.games, dtype=torch.int32, device=self.device
        )
        self.trace = torch.zeros(
            (self.games, abi.TRACES, abi.TRACE_WORDS) if tracing else (1,),
            dtype=torch.int32,
            device=self.device,
        )
        self.command_counts = [0] * self.games
        self.announcement_counts = [0] * self.games
        self.payment_counts = [0] * self.games
        self.restricted_spend_counts = [0] * self.games
        # Producers of the replay observation queues; always empty here.
        self.draw_counts = [0] * self.games
        self.action_observation_counts = [0] * self.games

    # ------------------------------------------------------------------
    # Tensor inventory.

    SHARED = (
        "programs",
        "definitions",
        "public_colors",
        "search_definitions",
        "activations",
        "spell_modes",
        "ability_templates",
        "source_requirements",
    )
    INPUT_NAMES = (
        "commands",
        "moves",
        "declarations",
        "selections",
        "announcements",
        "payments",
        "restricted_spends",
        "draw_observations",
        "action_observations",
        "look_observations",
        "public_move_observations",
        "search_observations",
    )

    def tensors(self):
        """Every state tensor by name: per-game rows first, then shared tables."""
        names = (
            *PER_GAME,
            *INPUTS,
            "look_history",
            "look_known",
            "target_options",
            "library_positions",
            *self.SHARED,
        )
        return {name: getattr(self, name) for name in names}

    @classmethod
    def shared_tensor_names(cls):
        return cls.SHARED

    def shared_storage_bytes(self):
        return sum(getattr(self, name).numel() * 4 for name in self.SHARED)

    def storage_bytes(self):
        return (
            sum(x.numel() * x.element_size() for x in self.tensors().values())
            + self.trace.numel() * self.trace.element_size()
            + self.work_budgets.numel() * self.work_budgets.element_size()
        )

    # ------------------------------------------------------------------
    # Inputs. The host stages them, unless a GPU decision layer has claimed
    # the input queues (claim_device_inputs) and writes them itself.

    def require_host_inputs(self):
        if getattr(self, "device_input_owner", None) is not None:
            raise RuntimeError("Inputs belong to the GPU decision layer")

    def claim_device_inputs(self, owner):
        self.require_host_inputs()
        pending = self.headers[:, [abi.H["command"], abi.H["command_count"]]].tolist()
        if any(cursor != count for cursor, count in pending):
            raise ValueError("Consume queued host commands before handing over inputs")
        self.device_input_owner = owner

    def release_device_inputs(self, owner):
        if getattr(self, "device_input_owner", None) is not owner:
            raise ValueError("Only the current input owner may release them")
        counts = self.headers[:, [abi.H["command_count"], abi.H["announcement_count"]]]
        counts = counts.tolist()
        self.command_counts = [row[0] for row in counts]
        self.announcement_counts = [row[1] for row in counts]
        self.device_input_owner = None

    def enqueue(self, game, commands):
        """Append commands (rows of COMMAND_WORDS integers) to one game's queue."""
        from mtgai.rules.input_transport import compact

        self.require_host_inputs()
        if not 0 <= game < self.games:
            raise ValueError("Unknown game")
        if not commands:
            return
        if any(
            len(row) != abi.COMMAND_WORDS or any(type(x) is not int for x in row)
            for row in commands
        ):
            raise ValueError("Commands are rows of five integers")
        if self.command_counts[game] + len(commands) > abi.COMMANDS:
            compact(self, game)
        start = self.command_counts[game]
        end = start + len(commands)
        if end > abi.COMMANDS:
            raise ValueError("Command queue is full")
        self.commands[game, start:end] = self.torch.tensor(
            commands, dtype=self.torch.int32, device=self.device
        )
        self.headers[game, abi.H["command_count"]] = end
        self.command_counts[game] = end

    def stage_announcement(
        self, game, row, *, payments=(), convoke=(), restricted_spends=()
    ):
        """Append an announcement and its payment rows; return its index."""
        from mtgai.rules.staged_inputs import announcement

        self.require_host_inputs()
        return announcement(
            self, game, row, payments, restricted_spends, convoke=convoke
        )

    def submit_declaration(self, game, kind, player, rows):
        """Declare attackers or blockers (``kind`` names the command)."""
        from mtgai.rules.staged_inputs import declaration

        declaration(self, game, kind, player, rows)

    def write_input_rows(self, game, name, rows):
        """Damage assignment (``declarations``) or object ``selections`` rows."""
        widths = {
            "declarations": len(abi.DAMAGE_ASSIGNMENT_FIELD),
            "selections": len(abi.SELECTION),
        }
        if name not in widths or not 0 <= game < self.games:
            raise ValueError("Unknown input rows")
        target = getattr(self, name)
        if len(rows) > target.shape[1] or any(
            len(row) != widths[name] or any(type(w) is not int for w in row)
            for row in rows
        ):
            raise ValueError("Input rows do not fit their layout")
        if rows:
            target[game, : len(rows)] = self.torch.tensor(
                rows, dtype=self.torch.int32, device=self.device
            )

    # ------------------------------------------------------------------
    # Running.

    def advance(self, budget=64, *, budgets=None):
        """Run every game until it waits or has done ``budget`` units of work."""
        if type(budget) is not int or budget <= 0:
            raise ValueError("A positive work budget is required")
        if budgets is None:
            self.work_budgets.fill_(budget)
        else:
            if len(budgets) != self.games or any(
                type(v) is not int or not 0 <= v <= budget for v in budgets
            ):
                raise ValueError("One work budget per game, at most ``budget``")
            self.work_budgets.copy_(
                self.torch.tensor(budgets, dtype=self.torch.int32, device=self.device)
            )
        self.launch_advance(budget)

    def advance_device(
        self,
        active,
        budget=64,
        *,
        mana_observations=None,
        restricted_spends=None,
        payments=None,
    ):
        """Advance the games selected by a CUDA boolean mask, without host reads."""
        if (
            active.shape != (self.games,)
            or active.dtype != self.torch.bool
            or active.device != self.headers.device
        ):
            raise ValueError("One CUDA boolean per game")
        self.work_budgets.copy_(active.to(self.torch.int32) * budget)
        self.launch_advance(
            budget,
            mana_observations=mana_observations,
            restricted_spends=restricted_spends,
            payments=payments,
        )

    def _native_arguments(self, budget, *, payments=None, restricted_spends=None):
        return self.native_arguments(
            budget, payments=payments, restricted_spends=restricted_spends
        )

    def native_arguments(self, budget, *, payments=None, restricted_spends=None):
        """The rules kernels' state arguments, in their declared order."""
        payment_rows = self.payments if payments is None else payments
        spends = (
            self.restricted_spends if restricted_spends is None else restricted_spends
        )
        return [
            self.headers,
            self.objects,
            self.subscriptions,
            self.events,
            self.pending,
            self.stack,
            self.mana,
            self.stats,
            self.effects,
            self.look_history,
            self.look_known,
            self.look_state,
            self.look_observations,
            self.target_options,
            self.combat,
            self.declarations,
            self.action_permissions,
            self.turn_objects,
            self.draw_observations,
            self.public_move_observations,
            self.public_move_observation_capacity,
            self.selections,
            self.selection_capacity,
            self.announcements,
            self.announcement_capacity,
            payment_rows,
            payment_rows.shape[1],
            self.action_observations,
            self.resolution_snapshot,
            self.definitions,
            len(self.definitions),
            self.activations,
            len(self.activations),
            self.spell_modes,
            len(self.spell_modes),
            self.ability_templates,
            len(self.ability_templates),
            self.commands,
            self.moves,
            self.programs,
            self.source_requirements,
            self.source_lki,
            self.trace,
            self.games,
            self.slots,
            self.move_capacity,
            len(self.programs),
            budget,
            int(self.tracing),
            self.public_colors,
            len(self.public_colors),
            self.restricted_mana,
            spends,
            spends.shape[1],
            self.search_observations,
            self.search_definitions,
            len(self.search_definitions),
            self.search_observation_capacity,
            self.spell_copy_snapshots,
            self.library_positions,
            self.library_position_banks,
            self.work_budgets,
        ]

    def launch_advance(
        self, budget, *, mana_observations=None, restricted_spends=None, payments=None
    ):
        observer, capacity = self.headers, 0
        if mana_observations is not None:
            width = len(abi.MANA_OBSERVATION)
            observer = mana_observations
            capacity = (observer.shape[1] - 3) // width
        self.module.launch(
            "rules_advance",
            self.native_arguments(
                budget, payments=payments, restricted_spends=restricted_spends
            )
            + [observer, capacity],
            self.games * 32,
            threads=128,
        )

    def start_games(self, seeds, mask=None):
        """Shuffle the libraries of games still at their opening (``seeds``: uint32)."""
        torch = self.torch
        mask = (
            torch.ones(self.games, dtype=torch.bool, device=self.device)
            if mask is None
            else mask
        )
        self.module.launch(
            "rules_initial_shuffle",
            [
                self.headers,
                self.objects,
                self.turn_objects,
                torch.tensor(seeds, dtype=torch.int64, device=self.device),
                mask,
                self.games,
                self.slots,
            ],
            self.games,
            threads=64,
        )

    # ------------------------------------------------------------------
    # Reading state.

    def header(self, game):
        row = self.headers[game].tolist()
        return {name: row[index] for name, index in abi.H.items()}

    def snapshots(self, games, *, include_inputs=True):
        """Snapshots of several games, keyed by game index."""
        return {
            game: self.snapshot(game, include_inputs=include_inputs) for game in games
        }

    def snapshot(self, game, *, include_inputs=True):
        """One game's state as lists, by tensor name, plus its named header."""
        if self.device.type == "cuda":
            self.torch.cuda.synchronize()
        result = {
            name: getattr(self, name)[game].tolist()
            for name in PER_GAME
            if name
            not in (
                "look_observations",
                "draw_observations",
                "action_observations",
                "public_move_observations",
                "search_observations",
            )
        }
        result["target_options"] = self.target_options[game].tolist()
        header = result["headers"]
        result["header"] = {name: header[index] for name, index in abi.H.items()}
        result["stack"] = result["stack"][: header[abi.H["stack_count"]]]
        result["pending"] = [
            row for row in result["pending"] if row[abi.FRAME["valid"]]
        ]
        result["object_choice_request"] = object_choice_request(
            header, result["target_options"]
        )
        if self.tracing:
            result["trace"] = self.trace[game, : header[abi.H["trace_count"]]].tolist()
        return result
