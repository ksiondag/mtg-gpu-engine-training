"""Exact colorless noncreature artifact token with one chosen-color mana."""

from mtgai.rules.card_specs import CardSpec, TapManaAbilitySpec
from mtgai.rules.schema import CARD_KIND

SPEC = CardSpec(
    definition=106565,
    kind=CARD_KIND["ARTIFACT"],
    program="permanent_spell",
    mana_abilities=(
        TapManaAbilitySpec(ability=183, amount=1, color_choices=31, sacrifice=True),
    ),
)
