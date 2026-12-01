"""Prepared entry and a self-entry surveil compose existing rule services."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, PreparationSpec
from mtgai.rules.schema import CARD_KIND, EVENT, PREDICATE, ZONE

SPEC = CardSpec(
    definition=106265,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    preparation=PreparationSpec(face=106266, enters_ability=204300),
    triggers=(
        TriggerSpec(
            ability=121445,
            event=EVENT["ZONE_CHANGED"],
            program="surveil_one",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
)
