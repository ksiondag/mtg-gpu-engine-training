"""Shared printed 2/2 colorless Wizard Soldier Cadet token profile."""

from mtgai.rules.card_specs import CardSpec, TokenColorBasis
from mtgai.rules.schema import CARD_KIND

SPEC = CardSpec(
    definition=106551,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    token_color_basis=TokenColorBasis(106317, 208180, 0),
)
