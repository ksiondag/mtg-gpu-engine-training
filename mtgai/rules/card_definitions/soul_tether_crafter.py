"""Crafter's exact prepared printing reuses the shared Soul Tether program."""

from mtgai.rules.card_specs import CardSpec
from mtgai.rules.schema import CARD_KIND

SPEC = CardSpec(
    definition=106340,
    kind=CARD_KIND["SORCERY"],
    program="soul_tether",
    prepared_only=True,
)
