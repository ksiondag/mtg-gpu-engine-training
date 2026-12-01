"""Prodigy's prepared Soul Tether reuses the existing Heartwood program."""

from mtgai.rules.card_specs import CardSpec
from mtgai.rules.schema import CARD_KIND

SPEC = CardSpec(
    definition=106410,
    kind=CARD_KIND["SORCERY"],
    program="soul_tether",
    prepared_only=True,
)
