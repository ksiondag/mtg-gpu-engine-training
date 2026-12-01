"""Nonlegendary Jace token: loyalty costs reuse shared surveil/draw programs."""

from mtgai.rules.card_specs import CardSpec, LoyaltyAbilitySpec
from mtgai.rules.schema import CARD_KIND

SPEC = CardSpec(
    definition=106555,
    kind=CARD_KIND["PLANESWALKER"],
    program="permanent_spell",
    loyalty_abilities=(
        LoyaltyAbilitySpec(208424, -1, "surveil_one"),
        LoyaltyAbilitySpec(208425, -3, "draw_one_controller"),
    ),
)
