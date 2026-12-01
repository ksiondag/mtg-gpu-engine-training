"""Draw and grouped discard create one independently targeted counted reflexive."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.programs import ProgramRef
from mtgai.rules.schema import (
    CARD_KIND,
    EVENT,
    OP,
    PREDICATE,
    TARGET_FILTER,
    TARGET_FLAG,
    ZONE,
    F,
)

SPEC = CardSpec(
    definition=106264,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "cryomancer_draw_discard",
            (
                (OP["DRAW_CONTROLLER"], 0, 0),
                (OP["DRAW_CONTROLLER"], 0, 0),
                (OP["DISCARD_CONTROLLER_GROUP"], 2, 0),
                (OP["QUEUE_DISCARD_REFLEXIVE"], ProgramRef("cryomancer_tap_stun"), 0),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "cryomancer_tap_stun",
            (
                (
                    OP["REFLEXIVE_ENTRY"],
                    208426,
                    TARGET_FILTER["CREATURE"] | TARGET_FLAG["OPTIONAL"],
                ),
                (OP["TAP_TARGET_GROUP"], 0, 0),
                (OP["ADD_TARGET_GROUP_COUNTER"], F["stun_counters"], 1),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "cryomancer_graveyard_draw",
            (
                (OP["DRAW_CONTROLLER"], 0, 0),
                (OP["DRAW_CONTROLLER"], 0, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            208125,
            EVENT["ZONE_CHANGED"],
            "cryomancer_draw_discard",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
    activations=(
        ActivationSpec(
            208126,
            ZONE["graveyard"],
            "{3}{U}{U}",
            "cryomancer_graveyard_draw",
            source_move_to=ZONE["exile"],
        ),
    ),
)
