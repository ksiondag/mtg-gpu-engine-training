"""Ordered opponent damage, reveal and caster-selected nonland discard."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, OP, REVEALED_HAND_SELECTOR, TARGET_FILTER

SPEC = CardSpec(
    definition=106393,
    kind=CARD_KIND["SORCERY"],
    program="stinging_vitriol",
    target_filter=TARGET_FILTER["OPPONENT_PLAYER"],
    programs=(
        EffectProgram(
            "stinging_vitriol",
            (
                (OP["DAMAGE_TARGET"], 2, 0),
                (OP["REVEAL_TARGET_HAND"], 0, 0),
                (
                    OP["CHOOSE_TARGET_HAND_DISCARD"],
                    REVEALED_HAND_SELECTOR["NONLAND"],
                    0,
                ),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
