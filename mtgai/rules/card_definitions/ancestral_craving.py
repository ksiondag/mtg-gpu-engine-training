"""Exact prepared instant: three sequential draws then ordinary life loss."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, OP, TARGET_FILTER

SPEC = CardSpec(
    definition=106278,
    kind=CARD_KIND["INSTANT"],
    program="ancestral_craving",
    prepared_only=True,
    target_filter=TARGET_FILTER["PLAYER"],
    programs=(
        EffectProgram(
            "ancestral_craving",
            (
                (OP["DRAW_TARGET_PLAYER"], 0, 0),
                (OP["DRAW_TARGET_PLAYER"], 0, 0),
                (OP["DRAW_TARGET_PLAYER"], 0, 0),
                (OP["LOSE_TARGET_PLAYER_LIFE"], 3, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
