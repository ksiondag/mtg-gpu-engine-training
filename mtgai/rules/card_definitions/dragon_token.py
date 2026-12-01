"""Derived five/five red flying Dragon, created by creature Kiora."""

from mtgai.rules.card_specs import CardSpec, TokenColorBasis
from mtgai.rules.schema import CARD_COLOR, CARD_KIND, KEYWORD

SPEC = CardSpec(
    definition=106557,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["FLYING"],
    token_color_basis=TokenColorBasis(
        106492,
        202750,
        CARD_COLOR["RED"],
        named=False,
        enters=True,
        keywords=KEYWORD["FLYING"],
    ),
)
