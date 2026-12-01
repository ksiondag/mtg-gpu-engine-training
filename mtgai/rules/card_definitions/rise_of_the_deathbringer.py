"""Both Rise modes compose current-power, actual-draw and fixed-set services."""

from mtgai.rules.card_specs import (
    CardSpec,
    EffectProgram,
    SpellModeSpec,
    SpellModesSpec,
)
from mtgai.rules.schema import CARD_KIND, OP

SPEC = CardSpec(
    definition=106292,
    kind=CARD_KIND["INSTANT"],
    program="rise_draw",
    spell_modes=SpellModesSpec(
        208153,
        (SpellModeSpec(208152, "rise_draw"), SpellModeSpec(76815, "rise_sweep")),
    ),
    programs=(
        EffectProgram(
            "rise_draw",
            (
                (OP["READ_GREATEST_CONTROLLED_CREATURE_POWER"], 0, 0),
                (OP["DRAW_CONTROLLER_VALUE"], 0, 0),
                (OP["LOSE_CONTROLLER_DRAWN_LIFE"], 0, 0),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "rise_sweep",
            ((OP["MODIFY_ALL_CREATURES"], -3, -3), (OP["END"], 0, 0)),
        ),
    ),
)
