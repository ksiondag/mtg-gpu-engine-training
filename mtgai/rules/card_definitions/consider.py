"""Consider composes surveil-one and ordinary controller draw, in that order."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, LOOK, OP

SPEC = CardSpec(
    definition=106571,
    kind=CARD_KIND["INSTANT"],
    program="consider_surveil_draw",
    programs=(
        EffectProgram(
            "consider_surveil_draw",
            (
                (OP["LOOK_ONE"], LOOK["SURVEIL"], 1),
                (OP["DRAW_CONTROLLER"], 0, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
