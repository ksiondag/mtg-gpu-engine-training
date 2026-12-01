"""Both printed modes lose controller life before the chosen effect."""

from mtgai.rules.card_specs import (
    CardSpec,
    EffectProgram,
    SpellModeSpec,
    SpellModesSpec,
)
from mtgai.rules.schema import CARD_KIND, OP, TARGET_FILTER, TARGET_INFORMATION

SPEC = CardSpec(
    definition=106301,
    kind=CARD_KIND["SORCERY"],
    program="mercy_destroy",
    spell_modes=SpellModesSpec(
        208165,
        (
            SpellModeSpec(
                208163, "mercy_destroy", TARGET_FILTER["CREATURE_OR_PLANESWALKER"]
            ),
            SpellModeSpec(208164, "mercy_empower"),
        ),
    ),
    programs=(
        EffectProgram(
            "mercy_destroy",
            (
                (OP["LOSE_CONTROLLER_LIFE"], 2, 0),
                (OP["DESTROY_TARGET"], TARGET_INFORMATION["CURRENT"], 0),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "mercy_empower",
            (
                (OP["LOSE_CONTROLLER_LIFE"], 2, 0),
                (OP["EMPOWER"], 106555, 6),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
