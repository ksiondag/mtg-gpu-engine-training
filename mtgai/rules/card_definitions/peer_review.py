"""Both Peer Review printings use one token-then-surveil program."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, LOOK, OP

SPEC = CardSpec(
    definition=106266,
    kind=CARD_KIND["SORCERY"],
    program="peer_review",
    prepared_only=True,
    programs=(
        EffectProgram(
            "peer_review",
            (
                (OP["CREATE_TOKENS"], 106551, 1),
                (OP["LOOK_ONE"], LOOK["SURVEIL"], 1),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
