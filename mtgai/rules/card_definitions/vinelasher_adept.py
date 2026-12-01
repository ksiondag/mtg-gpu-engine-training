"""Full Vinelasher: reach, targeted ETB counters and basic landcycling2."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import BasicLandcyclingSpec, CardSpec, EffectProgram
from mtgai.rules.schema import (
    CARD_KIND,
    EVENT,
    KEYWORD,
    OP,
    PREDICATE,
    TARGET_FILTER,
    ZONE,
    F,
)

SPEC = CardSpec(
    definition=106354,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["REACH"],
    programs=(
        EffectProgram(
            "vinelasher_counters",
            ((OP["ADD_TARGET_COUNTER"], F["counters"], 3), (OP["END"], 0, 0)),
        ),
    ),
    triggers=(
        TriggerSpec(
            208214,
            EVENT["ZONE_CHANGED"],
            "vinelasher_counters",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
            target_filter=TARGET_FILTER["CREATURE"],
        ),
    ),
    basic_landcycling=(BasicLandcyclingSpec(170331, "{2}"),),
)
