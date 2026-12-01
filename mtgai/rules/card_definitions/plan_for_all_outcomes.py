"""Plan composes optional permanent placement and turn-global cast history."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec
from mtgai.rules.schema import (
    CARD_KIND,
    EVENT,
    PREDICATE,
    RELATION,
    TARGET_FILTER,
    TARGET_FLAG,
    ZONE,
)

SPEC = CardSpec(
    definition=106261,
    kind=CARD_KIND["ENCHANTMENT"],
    program="permanent_spell",
    triggers=(
        TriggerSpec(
            208121,
            EVENT["ZONE_CHANGED"],
            "owner_library_placement",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
            target_filter=TARGET_FILTER["OTHER_NONLAND_PERMANENT"]
            | TARGET_FLAG["OPTIONAL"],
        ),
        TriggerSpec(
            208122,
            EVENT["SPELL_CAST"],
            "empower_jace_one",
            relation=RELATION["CONTROLLER"],
            predicate=PREDICATE["FIRST_NONCREATURE_CAST"],
        ),
    ),
)
