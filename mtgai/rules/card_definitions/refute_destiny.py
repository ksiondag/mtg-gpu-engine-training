"""Refute Destiny composes current-color targeting, exile and surveil one."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_COLOR, CARD_KIND, LOOK, OP, TARGET_FILTER, ZONE
from mtgai.rules.target_filters import with_required_colors

SPEC = CardSpec(
    definition=106243,
    kind=CARD_KIND["SORCERY"],
    program="refute_destiny",
    target_filter=with_required_colors(
        TARGET_FILTER["CREATURE_OR_PLANESWALKER"],
        CARD_COLOR["GREEN"] | CARD_COLOR["BLUE"],
    ),
    programs=(
        EffectProgram(
            "refute_destiny",
            (
                (OP["MOVE_TARGET"], ZONE["battlefield"], ZONE["exile"]),
                (OP["LOOK_ONE"], LOOK["SURVEIL"], 1),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
