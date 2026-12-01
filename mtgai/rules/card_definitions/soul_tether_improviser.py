"""The prepared Soul Tether creates its named token through the shared service."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, OP

SPEC = CardSpec(
    definition=106377,
    kind=CARD_KIND["SORCERY"],
    program="soul_tether",
    prepared_only=True,
    programs=(
        EffectProgram(
            "soul_tether",
            ((OP["CREATE_TOKENS"], 106561, 1), (OP["END"], 0, 0)),
        ),
    ),
)
