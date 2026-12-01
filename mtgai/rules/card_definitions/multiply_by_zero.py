"""Multiply by Zero composes creature targeting with temporary base-setting."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, OP, TARGET_FILTER

SPEC = CardSpec(
    definition=106287,
    kind=CARD_KIND["INSTANT"],
    program="multiply_by_zero",
    target_filter=TARGET_FILTER["CREATURE"],
    programs=(
        EffectProgram(
            "multiply_by_zero", ((OP["SET_BASE_TARGET"], 0, 0), (OP["END"], 0, 0))
        ),
    ),
)
