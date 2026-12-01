"""Precise Redaction composes typed spell targeting and shared countering."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, OP, TARGET_FILTER

SPEC = CardSpec(
    definition=106262,
    kind=CARD_KIND["INSTANT"],
    program="counter_target_spell",
    target_filter=TARGET_FILTER["WHITE_OR_BLACK_SPELL"],
    programs=(
        EffectProgram(
            "counter_target_spell",
            ((OP["COUNTER_TARGET_SPELL"], 0, 0), (OP["END"], 0, 0)),
        ),
    ),
)
