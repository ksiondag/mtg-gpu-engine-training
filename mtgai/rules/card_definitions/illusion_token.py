"""Exact blue 1/1 Illusion token, without innate abilities."""

from mtgai.rules.card_specs import CardSpec
from mtgai.rules.schema import CARD_KIND

SPEC = CardSpec(
    definition=106554,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
)
