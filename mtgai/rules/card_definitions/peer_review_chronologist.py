"""The Chronologist inset reuses ordinary Peer Review's effect."""

from mtgai.rules.card_specs import CardSpec
from mtgai.rules.schema import CARD_KIND

SPEC = CardSpec(
    definition=106370,
    kind=CARD_KIND["SORCERY"],
    program="peer_review",
    prepared_only=True,
)
