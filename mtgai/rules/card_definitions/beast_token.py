"""Derived green4/4 Beast with printed trample; no ordinary castable card."""

from mtgai.rules.card_specs import CardSpec, TokenColorBasis
from mtgai.rules.schema import CARD_COLOR, CARD_KIND, KEYWORD

SPEC = CardSpec(
    definition=106558,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["TRAMPLE"],
    token_color_basis=TokenColorBasis(
        106331,
        208188,
        CARD_COLOR["GREEN"],
        named=False,
        enters=False,
        keywords=KEYWORD["TRAMPLE"],
    ),
)
