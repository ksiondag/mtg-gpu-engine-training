"""Actual packet damage feeds a retained excess result into Empower."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, OP, TARGET_FILTER

SPEC = CardSpec(
    definition=106328,
    kind=CARD_KIND["INSTANT"],
    program="violent_echoes",
    target_filter=TARGET_FILTER["CREATURE_OR_PLANESWALKER"],
    programs=(
        EffectProgram(
            "violent_echoes",
            (
                (OP["DAMAGE_TARGET_RESULT"], 6, 0),
                (OP["EMPOWER_EXCESS"], 106555, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
