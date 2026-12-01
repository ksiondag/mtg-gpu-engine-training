"""All-origin land entry life and independent Plains entry creature counter."""

from mtgai.rules.ability_specs import EventEntryTypesSpec, TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import (
    CARD_KIND,
    CARD_TYPE,
    EVENT,
    OP,
    RELATION,
    TARGET_FILTER,
    ZONE,
    F,
)

SPEC = CardSpec(
    definition=106444,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    triggers=(
        TriggerSpec(
            20686,
            EVENT["ZONE_CHANGED"],
            "koth_homestead_life",
            to_zone=ZONE["battlefield"],
            relation=RELATION["CONTROLLER"],
            entry_types=EventEntryTypesSpec(CARD_TYPE["LAND"]),
        ),
        TriggerSpec(
            208309,
            EVENT["ZONE_CHANGED"],
            "koth_homestead_counter",
            to_zone=ZONE["battlefield"],
            relation=RELATION["CONTROLLER"],
            entry_types=EventEntryTypesSpec(CARD_TYPE["LAND"], plains=1),
            target_filter=TARGET_FILTER["CREATURE"],
        ),
    ),
    programs=(
        EffectProgram(
            "koth_homestead_life", ((OP["GAIN_CONTROLLER"], 1, 0), (OP["END"], 0, 0))
        ),
        EffectProgram(
            "koth_homestead_counter",
            ((OP["ADD_TARGET_COUNTER"], F["counters"], 1), (OP["END"], 0, 0)),
        ),
    ),
)
