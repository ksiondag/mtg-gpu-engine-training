"""Last Gasp: printed rules composed from shared rule services."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, OP, TARGET_FILTER

SPEC = CardSpec(
    definition=106285,
    kind=CARD_KIND["INSTANT"],
    program="last_gasp_modify",
    target_filter=TARGET_FILTER["CREATURE"],
    programs=(
        EffectProgram(
            "last_gasp_modify", ((OP["MODIFY_TARGET"], -3, -3), (OP["END"], 0, 0))
        ),
    ),
)
