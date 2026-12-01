"""The one-hybrid Phytomedic front composes ordinary prepared entry."""

from mtgai.rules.card_specs import CardSpec, PreparationSpec
from mtgai.rules.schema import CARD_KIND

SPEC = CardSpec(
    definition=106365,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    preparation=PreparationSpec(face=106366, enters_ability=204300),
)
