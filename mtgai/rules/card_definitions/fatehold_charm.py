"""Fatehold Charm composes draw/Empower, owner-hand return and team modifiers."""

from mtgai.rules.card_specs import (
    CardSpec,
    EffectProgram,
    SpellModeSpec,
    SpellModesSpec,
)
from mtgai.rules.schema import CARD_KIND, OP, TARGET_FILTER

SPEC = CardSpec(
    definition=106368,
    kind=CARD_KIND["INSTANT"],
    program="fatehold_draw_empower",
    spell_modes=SpellModesSpec(
        208235,
        (
            SpellModeSpec(208233, "fatehold_draw_empower"),
            SpellModeSpec(62365, "fatehold_return", TARGET_FILTER["SPELL_OR_CREATURE"]),
            SpellModeSpec(208234, "fatehold_team"),
        ),
    ),
    programs=(
        EffectProgram(
            "fatehold_draw_empower",
            (
                (OP["DRAW_CONTROLLER"], 1, 0),
                (OP["EMPOWER"], 106555, 2),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "fatehold_return",
            ((OP["RETURN_TARGET_OWNER_HAND"], 0, 0), (OP["END"], 0, 0)),
        ),
        EffectProgram(
            "fatehold_team",
            ((OP["MODIFY_CONTROLLER_CREATURES"], 1, 2), (OP["END"], 0, 0)),
        ),
    ),
)
