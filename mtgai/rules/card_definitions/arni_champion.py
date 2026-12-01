"""Another controlled creature entry reads current or last-departure power."""

from mtgai.rules.ability_specs import EventEntryTypesSpec, TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import (
    CARD_KIND,
    CARD_TYPE,
    EVENT,
    KEYWORD,
    OP,
    PREDICATE,
    RELATION,
    ZONE,
)

SPEC = CardSpec(
    definition=106488,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["TRAMPLE"],
    programs=(
        EffectProgram(
            "arni_entry_power",
            (
                (OP["MODIFY_SOURCE_ENTRY_POWER"], 0, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            208375,
            EVENT["ZONE_CHANGED"],
            "arni_entry_power",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["OTHER_SUBJECT"],
            relation=RELATION["CONTROLLER"],
            entry_types=EventEntryTypesSpec(CARD_TYPE["CREATURE"]),
        ),
    ),
)
