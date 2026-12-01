"""Fateseer's prepared-only inset shares the Peer Review program and Cadet."""

from mtgai.rules.card_specs import CardSpec
from mtgai.rules.schema import CARD_KIND

SPEC = CardSpec(
    definition=106386,
    kind=CARD_KIND["SORCERY"],
    program="peer_review",
    prepared_only=True,
)
