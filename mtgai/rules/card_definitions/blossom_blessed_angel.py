"""The creature front composes shared entry preparation and printed keywords."""

from mtgai.rules.card_specs import CardSpec, PreparationSpec
from mtgai.rules.schema import CARD_KIND, KEYWORD

SPEC = CardSpec(
    definition=106227,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["FLYING"] | KEYWORD["VIGILANCE"],
    preparation=PreparationSpec(face=106228, enters_ability=204300),
)
