"""Prepared Unwind uses current upper mana-value eligibility, bounce and surveil."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, LOOK, OP, TARGET_FILTER, ZONE
from mtgai.rules.target_filters import with_maximum_mana_value

SPEC = CardSpec(
    definition=106254,
    kind=CARD_KIND["SORCERY"],
    program="unwind_history",
    prepared_only=True,
    target_filter=with_maximum_mana_value(TARGET_FILTER["OPPONENT_CREATURE"], 3),
    programs=(
        EffectProgram(
            "unwind_history",
            (
                (OP["MOVE_TARGET"], ZONE["battlefield"], ZONE["hand"]),
                (OP["LOOK_ONE"], LOOK["SURVEIL"], 1),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
