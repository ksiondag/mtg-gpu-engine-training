"""This vanilla printing uses only ordinary creature entry and public metadata."""

from mtgai.rules.card_specs import CardSpec
from mtgai.rules.schema import CARD_KIND

SPEC = CardSpec(
    definition=106486,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
)
