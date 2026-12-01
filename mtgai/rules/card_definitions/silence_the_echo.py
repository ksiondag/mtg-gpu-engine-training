"""FRA Silence: typed additional cost plus shared target destruction."""

from mtgai.rules.card_specs import CardSpec, EffectProgram, SacrificeOrPaySpec
from mtgai.rules.schema import (
    CARD_KIND,
    CARD_TYPE,
    OP,
    TARGET_FILTER,
    TARGET_INFORMATION,
)

SPEC = CardSpec(
    definition=106295,
    kind=CARD_KIND["SORCERY"],
    program="silence_destroy",
    target_filter=TARGET_FILTER["CREATURE_OR_PLANESWALKER"],
    sacrifice_or_pay=SacrificeOrPaySpec(
        208159, CARD_TYPE["CREATURE"] | CARD_TYPE["PLANESWALKER"], 3
    ),
    programs=(
        EffectProgram(
            "silence_destroy",
            (
                (OP["DESTROY_TARGET"], TARGET_INFORMATION["CURRENT"], 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
