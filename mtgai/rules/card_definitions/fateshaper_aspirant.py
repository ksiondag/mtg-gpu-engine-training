"""ETB modes share legendary-card targeting and permanent/temporary services."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import (
    CardSpec,
    EffectProgram,
    SpellModeSpec,
    TriggerModesSpec,
)
from mtgai.rules.schema import (
    CARD_KIND,
    EVENT,
    KEYWORD,
    OP,
    PREDICATE,
    TARGET_FILTER,
    TARGET_FLAG,
    ZONE,
    F,
)

SPEC = CardSpec(
    definition=106231,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    triggers=(
        TriggerSpec(
            208089,
            EVENT["ZONE_CHANGED"],
            "fateshaper_return",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
    trigger_modes=(
        TriggerModesSpec(
            208089,
            (
                SpellModeSpec(
                    208087,
                    "fateshaper_return",
                    TARGET_FILTER["OWN_GRAVEYARD_CARD"] | TARGET_FLAG["LEGENDARY"],
                ),
                SpellModeSpec(208088, "fateshaper_counter", TARGET_FILTER["CREATURE"]),
            ),
        ),
    ),
    programs=(
        EffectProgram(
            "fateshaper_return",
            ((OP["MOVE_TARGET"], ZONE["graveyard"], ZONE["hand"]), (OP["END"], 0, 0)),
        ),
        EffectProgram(
            "fateshaper_counter",
            (
                (OP["ADD_TARGET_COUNTER"], F["counters"], 1),
                (
                    OP["GRANT_TARGET_KEYWORDS"],
                    KEYWORD["VIGILANCE"] | KEYWORD["INDESTRUCTIBLE"],
                    0,
                ),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
