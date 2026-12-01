"""Fatehold composes flying and the shared prepared-entry service."""

from mtgai.rules.card_specs import CardSpec, PreparationSpec
from mtgai.rules.schema import CARD_KIND, KEYWORD

SPEC = CardSpec(
    definition=106369,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["FLYING"],
    preparation=PreparationSpec(face=106370, enters_ability=204300),
)
