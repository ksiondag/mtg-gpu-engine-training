"""Derived8/8 blue Leviathan with printed hexproof; never castable."""

from mtgai.rules.card_specs import CardSpec, TokenColorBasis
from mtgai.rules.schema import CARD_COLOR, CARD_KIND, KEYWORD

SPEC = CardSpec(
    definition=106556,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["HEXPROOF"],
    token_color_basis=TokenColorBasis(
        106518,
        208415,
        CARD_COLOR["BLUE"],
        named=False,
        enters=False,
        keywords=KEYWORD["HEXPROOF"],
        granted_loyalty_cost=-8,
    ),
)
