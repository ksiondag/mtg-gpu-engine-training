"""Perfected Theory chooses its spell program before targets and payment."""

from mtgai.rules.card_specs import (
    CardSpec,
    EffectProgram,
    SpellModeSpec,
    SpellModesSpec,
)
from mtgai.rules.schema import CARD_KIND, OP, TARGET_FILTER

SPEC = CardSpec(
    definition=106260,
    kind=CARD_KIND["INSTANT"],
    program="perfected_theory_one",
    spell_modes=SpellModesSpec(
        ability=208120,
        modes=(
            SpellModeSpec(11664, "perfected_theory_one", TARGET_FILTER["CREATURE"]),
            SpellModeSpec(208119, "perfected_theory_four", TARGET_FILTER["CREATURE"]),
        ),
    ),
    programs=(
        EffectProgram(
            "perfected_theory_one",
            ((OP["SET_BASE_TARGET"], 1, 1), (OP["END"], 0, 0)),
        ),
        EffectProgram(
            "perfected_theory_four",
            ((OP["SET_BASE_TARGET"], 4, 5), (OP["END"], 0, 0)),
        ),
    ),
)
