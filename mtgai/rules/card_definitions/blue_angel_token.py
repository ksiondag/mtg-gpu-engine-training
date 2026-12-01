"""Blue 3/3 flying Angel token."""

from mtgai.rules.card_specs import CardSpec
from mtgai.rules.schema import CARD_KIND, KEYWORD

SPEC = CardSpec(
    definition=106553,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["FLYING"],
)
