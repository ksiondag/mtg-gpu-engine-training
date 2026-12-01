"""Keeper composes ordinary artifact-creature entry with shared Empower."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec
from mtgai.rules.schema import CARD_KIND, EVENT, PREDICATE, ZONE

SPEC = CardSpec(
    definition=106416,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    triggers=(
        TriggerSpec(
            ability=208187,
            event=EVENT["ZONE_CHANGED"],
            program="empower_jace_two",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
)
