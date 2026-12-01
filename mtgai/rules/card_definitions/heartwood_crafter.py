"""Heartwood Crafter composes prepared entry and restricted colorless tap mana."""

from mtgai.rules.card_specs import CardSpec, PreparationSpec, TapManaAbilitySpec
from mtgai.rules.mana_cost import SYMBOLS
from mtgai.rules.schema import CARD_KIND, MANA_RESTRICTION

SPEC = CardSpec(
    definition=106339,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    preparation=PreparationSpec(face=106340, enters_ability=204300),
    mana_abilities=(
        TapManaAbilitySpec(
            ability=208198,
            color=SYMBOLS["C"],
            restriction=MANA_RESTRICTION["NOT_HAND_SPELL"],
        ),
    ),
)
