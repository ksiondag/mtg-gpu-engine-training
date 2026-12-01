"""The exact linked Omit Variables face reuses shared controller milling."""

from mtgai.rules.card_specs import CardSpec
from mtgai.rules.schema import CARD_KIND

SPEC = CardSpec(
    definition=106300,
    kind=CARD_KIND["SORCERY"],
    program="mill_controller_three",
    prepared_only=True,
)
