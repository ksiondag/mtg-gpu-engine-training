"""Owner placement retains its result for conditional damage to that owner."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, OP, TARGET_FILTER

SPEC = CardSpec(
    definition=106361,
    kind=CARD_KIND["INSTANT"],
    program="clash_owner_placement",
    target_filter=TARGET_FILTER["OTHER_NONLAND_PERMANENT"],
    programs=(
        EffectProgram(
            "clash_owner_placement",
            (
                (OP["MOVE_TARGET_OWNER_LIBRARY"], 0, 0),
                (OP["DAMAGE_TOP_PLACEMENT_OWNER"], 2, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
