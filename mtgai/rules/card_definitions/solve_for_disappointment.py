"""Caster-selected public hand discard, then independent empower Jace."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, OP, REVEALED_HAND_SELECTOR, TARGET_FILTER

SPEC = CardSpec(
    definition=106296,
    kind=CARD_KIND["SORCERY"],
    program="solve_for_disappointment",
    target_filter=TARGET_FILTER["OPPONENT_PLAYER"],
    programs=(
        EffectProgram(
            "solve_for_disappointment",
            (
                (OP["REVEAL_TARGET_HAND"], 0, 0),
                (
                    OP["CHOOSE_TARGET_HAND_DISCARD"],
                    REVEALED_HAND_SELECTOR["NONLAND_PERMANENT"],
                    0,
                ),
                (OP["EMPOWER"], 106555, 1),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
