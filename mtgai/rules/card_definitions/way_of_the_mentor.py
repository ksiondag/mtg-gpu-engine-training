"""Full Mentor composes Empower and one counter per own life-gain event."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec
from mtgai.rules.schema import CARD_KIND, EVENT, PREDICATE, RELATION, ZONE

SPEC = CardSpec(
    definition=106453,
    kind=CARD_KIND["ENCHANTMENT"],
    program="permanent_spell",
    triggers=(
        TriggerSpec(
            208320,
            EVENT["ZONE_CHANGED"],
            "empower_jace_five",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
        TriggerSpec(
            208323,
            EVENT["LIFE_GAINED"],
            "controller_planeswalker_loyalty",
            relation=RELATION["CONTROLLER"],
        ),
    ),
)
