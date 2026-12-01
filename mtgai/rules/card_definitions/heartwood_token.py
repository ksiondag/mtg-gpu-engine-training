"""Heartwood composes an artifact token with a chosen red-or-green tap ability."""

from mtgai.rules.card_specs import CardSpec, TapManaAbilitySpec
from mtgai.rules.mana_cost import SYMBOLS
from mtgai.rules.schema import CARD_KIND

SPEC = CardSpec(
    definition=106561,
    kind=CARD_KIND["ARTIFACT"],
    program="permanent_spell",
    mana_abilities=(
        TapManaAbilitySpec(
            ability=1131,
            color_choices=(1 << SYMBOLS["R"]) | (1 << SYMBOLS["G"]),
        ),
    ),
)
