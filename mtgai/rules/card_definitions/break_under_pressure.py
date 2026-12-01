"""Targeted opponent makes an untargeted greatest-current-mana-value sacrifice."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, CARD_TYPE, OP, TARGET_FILTER

SPEC = CardSpec(
    definition=106279,
    kind=CARD_KIND["INSTANT"],
    program="break_under_pressure",
    target_filter=TARGET_FILTER["OPPONENT_PLAYER"],
    programs=(
        EffectProgram(
            "break_under_pressure",
            (
                (
                    OP["MAY_SACRIFICE_CONTROLLED_TYPE"],
                    CARD_TYPE["CREATURE"] | CARD_TYPE["PLANESWALKER"],
                    2,
                ),
                (OP["GAIN_CONTROLLER"], 2, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
