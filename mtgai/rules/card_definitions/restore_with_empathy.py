"""Restore with Empathy composes own-graveyard targeting, movement and life gain."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, OP, TARGET_FILTER, ZONE

SPEC = CardSpec(
    definition=106347,
    kind=CARD_KIND["INSTANT"],
    program="restore_permanent_and_gain_four",
    target_filter=TARGET_FILTER["OWN_GRAVEYARD_PERMANENT_CARD"],
    programs=(
        EffectProgram(
            "restore_permanent_and_gain_four",
            (
                (OP["MOVE_TARGET"], ZONE["graveyard"], ZONE["hand"]),
                (OP["GAIN_CONTROLLER"], 4, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
