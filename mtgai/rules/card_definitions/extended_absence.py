"""Extended Absence composes exile, opponent damage and controller life gain."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, OP, TARGET_FILTER, ZONE

SPEC = CardSpec(
    definition=106283,
    kind=CARD_KIND["INSTANT"],
    program="extended_absence",
    target_filter=TARGET_FILTER["CREATURE_OR_PLANESWALKER"],
    programs=(
        EffectProgram(
            "extended_absence",
            (
                (OP["MOVE_TARGET"], ZONE["battlefield"], ZONE["exile"]),
                (OP["DAMAGE_OPPONENT"], 1, 0),
                (OP["GAIN_CONTROLLER"], 1, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
