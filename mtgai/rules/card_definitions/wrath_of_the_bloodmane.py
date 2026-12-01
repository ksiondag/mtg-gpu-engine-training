"""Wrath composes conditional generic cost and creature/walker damage."""

from mtgai.rules.card_specs import (
    CardSpec,
    ConditionalGenericReductionSpec,
    EffectProgram,
)
from mtgai.rules.schema import CARD_KIND, OP, SPELL_COST_CONDITION, TARGET_FILTER

SPEC = CardSpec(
    definition=106329,
    kind=CARD_KIND["INSTANT"],
    program="bloodmane_damage",
    target_filter=TARGET_FILTER["CREATURE_OR_PLANESWALKER"],
    conditional_generic_reduction=ConditionalGenericReductionSpec(
        ability=208186,
        amount=1,
        condition=SPELL_COST_CONDITION["CONTROLLED_LEGENDARY_CREATURE"],
    ),
    programs=(
        EffectProgram(
            "bloodmane_damage", ((OP["DAMAGE_TARGET"], 4, 0), (OP["END"], 0, 0))
        ),
    ),
)
