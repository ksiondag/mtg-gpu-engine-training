"""Unsummon: printed rules composed from shared rule services."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, OP, TARGET_FILTER, ZONE

SPEC = CardSpec(
    definition=106273,
    kind=CARD_KIND["INSTANT"],
    program="unsummon_return_creature",
    target_filter=TARGET_FILTER["CREATURE"],
    programs=(
        EffectProgram(
            "unsummon_return_creature",
            (
                (OP["MOVE_TARGET"], ZONE["battlefield"], ZONE["hand"]),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
