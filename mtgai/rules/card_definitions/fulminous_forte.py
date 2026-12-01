"""Choose-one instant composing a simultaneous sweep or one targeted packet."""

from mtgai.rules.card_specs import (
    CardSpec,
    EffectProgram,
    SpellModeSpec,
    SpellModesSpec,
)
from mtgai.rules.schema import CARD_KIND, OP, TARGET_FILTER

SPEC = CardSpec(
    definition=106314,
    kind=CARD_KIND["INSTANT"],
    program="forte_sweep",
    spell_modes=SpellModesSpec(
        208178,
        (
            SpellModeSpec(208177, "forte_sweep"),
            SpellModeSpec(
                102685, "forte_target", TARGET_FILTER["CREATURE_OR_PLANESWALKER"]
            ),
        ),
    ),
    programs=(
        EffectProgram(
            "forte_sweep",
            ((OP["DAMAGE_OPPOSING_CREATURES_PLANESWALKERS"], 1, 0), (OP["END"], 0, 0)),
        ),
        EffectProgram("forte_target", ((OP["DAMAGE_TARGET"], 5, 0), (OP["END"], 0, 0))),
    ),
)
