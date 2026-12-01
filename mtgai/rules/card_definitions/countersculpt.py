"""Behold-or-pay announcement, ordinary countering, then Jace empowerment."""

from mtgai.rules.card_specs import BeholdOrPaySpec, CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, OP, SUBTYPE, TARGET_FILTER

SPEC = CardSpec(
    definition=106250,
    kind=CARD_KIND["INSTANT"],
    program="countersculpt",
    target_filter=TARGET_FILTER["SPELL"],
    behold_or_pay=BeholdOrPaySpec(208106, SUBTYPE["JACE"], 1),
    programs=(
        EffectProgram(
            "countersculpt",
            (
                (OP["COUNTER_TARGET_SPELL"], 0, 0),
                (OP["EMPOWER"], 106555, 1),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
