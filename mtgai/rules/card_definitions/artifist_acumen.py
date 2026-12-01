"""Acumen composes a resolution-time team keyword grant and ordinary draw."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, KEYWORD, OP

SPEC = CardSpec(
    definition=106303,
    kind=CARD_KIND["SORCERY"],
    program="artifist_acumen",
    programs=(
        EffectProgram(
            "artifist_acumen",
            (
                (OP["GRANT_CONTROLLER_CREATURES_KEYWORDS"], KEYWORD["FIRST_STRIKE"], 0),
                (OP["DRAW_CONTROLLER"], 1, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
