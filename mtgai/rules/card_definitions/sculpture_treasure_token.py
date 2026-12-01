"""Exact colorless 1/1 artifact creature token with one chosen-color mana."""

from mtgai.rules.card_specs import CardSpec, TapManaAbilitySpec
from mtgai.rules.schema import CARD_KIND

SPEC = CardSpec(
    definition=106563,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    mana_abilities=(
        TapManaAbilitySpec(ability=183, amount=1, color_choices=31, sacrifice=True),
    ),
)
