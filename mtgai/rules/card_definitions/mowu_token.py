"""Exact legendary green3/3 Dog, with no innate abilities."""

from mtgai.rules.card_specs import CardSpec, TokenColorBasis
from mtgai.rules.schema import CARD_COLOR, CARD_KIND

SPEC = CardSpec(
    definition=106560,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    token_color_basis=TokenColorBasis(
        106506, 208396, CARD_COLOR["GREEN"], legendary=True
    ),
)
