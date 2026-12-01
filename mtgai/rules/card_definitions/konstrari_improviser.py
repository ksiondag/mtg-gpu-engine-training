"""Konstrari's creature front composes ordinary entry and preparation."""

from mtgai.rules.card_specs import CardSpec, PreparationSpec
from mtgai.rules.schema import CARD_KIND

SPEC = CardSpec(
    definition=106376,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    preparation=PreparationSpec(face=106377, enters_ability=204300),
)
