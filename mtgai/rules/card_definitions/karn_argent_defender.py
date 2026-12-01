"""Exact Argent Defender printing, composed with the global entry-trigger rule."""

from mtgai.rules.ability_specs import StaticAbilitySpec
from mtgai.rules.card_specs import CardSpec
from mtgai.rules.schema import CARD_KIND, CARD_TYPE, STATIC_RULE

SPEC = CardSpec(
    definition=106524,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    statics=(
        StaticAbilitySpec(
            208422,
            STATIC_RULE["TYPES_ENTER_DONT_TRIGGER"],
            entry_types=CARD_TYPE["ARTIFACT"] | CARD_TYPE["CREATURE"],
        ),
    ),
)
