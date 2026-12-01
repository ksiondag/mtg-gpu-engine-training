"""Winter composes typed counted power, sacrifice choice and a separate reflexive."""

from mtgai.rules.ability_specs import StaticAbilitySpec, TriggerSpec, ZoneCountPowerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.programs import Label, ProgramRef
from mtgai.rules.schema import (
    CARD_KIND,
    CARD_TYPE,
    EVENT,
    OP,
    PREDICATE,
    RELATION,
    STATIC_RULE,
    ZONE,
)

TYPES = CARD_TYPE["CREATURE"] | CARD_TYPE["PLANESWALKER"]
SPEC = CardSpec(
    definition=106485,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "winter_sacrifice",
            (
                (OP["MAY_SACRIFICE_CONTROLLED_TYPE"], TYPES, 0),
                (OP["BRANCH"], "paid", "done"),
                Label("paid"),
                (OP["QUEUE_REFLEXIVE"], ProgramRef("winter_opponent_sacrifice"), 0),
                Label("done"),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "winter_opponent_sacrifice",
            (
                (OP["REFLEXIVE_ENTRY"], 208435, 0),
                (OP["MAY_SACRIFICE_CONTROLLED_TYPE"], TYPES, 1),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            208370,
            EVENT["ZONE_CHANGED"],
            "winter_sacrifice",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
    statics=(
        StaticAbilitySpec(
            208371,
            STATIC_RULE["SELF_CONTROLLER_ZONE_COUNT_POWER"],
            relation=RELATION["CONTROLLER"],
            zone_count_power=ZoneCountPowerSpec(ZONE["graveyard"], 1, 1, TYPES),
        ),
    ),
)
