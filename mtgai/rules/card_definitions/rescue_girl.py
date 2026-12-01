"""Rescue Girl composes own-turn tap, another controlled permanent and return."""

from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, KEYWORD, OP, TARGET_FILTER, ZONE

SPEC = CardSpec(
    definition=106447,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["FLYING"],
    programs=(
        EffectProgram(
            "rescue_girl_return",
            (
                (OP["MOVE_TARGET"], ZONE["battlefield"], ZONE["hand"]),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    activations=(
        ActivationSpec(
            ability=208313,
            source_zone=ZONE["battlefield"],
            cost="",
            program="rescue_girl_return",
            target_filter=TARGET_FILTER["OTHER_CONTROLLED_PERMANENT"],
            tap=True,
            own_turn_only=True,
        ),
    ),
)
