"""Full token creation and flashback alternate casting cost."""

from mtgai.rules.card_specs import CardSpec, EffectProgram, FlashbackSpec
from mtgai.rules.schema import CARD_KIND, OP

SPEC = CardSpec(
    definition=106331,
    kind=CARD_KIND["SORCERY"],
    program="bestial_incursion",
    flashback=FlashbackSpec(192787, "{5}{G}"),
    programs=(
        EffectProgram(
            "bestial_incursion",
            (
                (OP["CREATE_TOKENS"], 106558, 1),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
