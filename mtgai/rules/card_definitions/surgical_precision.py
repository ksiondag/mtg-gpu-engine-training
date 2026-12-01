"""Choose a qualified destruction mode or ordinary draw/life sequence."""

from mtgai.rules.card_specs import (
    CardSpec,
    EffectProgram,
    SpellModeSpec,
    SpellModesSpec,
)
from mtgai.rules.schema import CARD_KIND, OP, TARGET_FILTER, TARGET_INFORMATION
from mtgai.rules.target_filters import with_minimum_toughness

SPEC = CardSpec(
    definition=106247,
    kind=CARD_KIND["SORCERY"],
    program="surgical_destroy",
    spell_modes=SpellModesSpec(
        208104,
        (
            SpellModeSpec(
                208102,
                "surgical_destroy",
                with_minimum_toughness(TARGET_FILTER["CREATURE"], 4),
            ),
            SpellModeSpec(208103, "surgical_draw"),
        ),
    ),
    programs=(
        EffectProgram(
            "surgical_destroy",
            (
                (OP["DESTROY_TARGET"], TARGET_INFORMATION["CURRENT"], 0),
                (OP["GAIN_CONTROLLER"], 1, 0),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "surgical_draw",
            (
                (OP["DRAW_CONTROLLER"], 0, 0),
                (OP["GAIN_CONTROLLER"], 2, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
