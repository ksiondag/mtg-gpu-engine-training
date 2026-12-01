"""Colorless 1/1 flying artifact creature token."""

from mtgai.rules.card_specs import CardSpec
from mtgai.rules.schema import CARD_KIND, KEYWORD

SPEC = CardSpec(
    definition=106564,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["FLYING"],
)
