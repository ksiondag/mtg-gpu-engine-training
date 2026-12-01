"""+3/+1 pump and exact-object impulse permission through next turn."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, OP, TARGET_FILTER

SPEC = CardSpec(
    definition=106305,
    kind=CARD_KIND["INSTANT"],
    program="blazing_crescendo",
    target_filter=TARGET_FILTER["CREATURE"],
    programs=(
        EffectProgram(
            "blazing_crescendo",
            (
                (OP["MODIFY_TARGET"], 3, 1),
                (OP["EXILE_TOP_PLAY_THROUGH_NEXT_TURN"], 0, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
