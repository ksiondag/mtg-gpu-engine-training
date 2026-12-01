"""The complete five-mode instant, composed through independent typed targets."""

from mtgai.rules.card_specs import (
    CardSpec,
    EffectProgram,
    SpellModeSpec,
    SpellModesSpec,
)
from mtgai.rules.schema import CARD_KIND, OP, TARGET_FILTER

SPEC = CardSpec(
    definition=106570,
    kind=CARD_KIND["INSTANT"],
    program="sublime_counter_spell",
    spell_modes=SpellModesSpec(
        137877,
        (
            SpellModeSpec(25846, "sublime_counter_spell", TARGET_FILTER["SPELL"]),
            SpellModeSpec(
                15503,
                "sublime_counter_ability",
                TARGET_FILTER["ACTIVATED_OR_TRIGGERED_ABILITY"],
            ),
            SpellModeSpec(
                94618, "sublime_bounce", TARGET_FILTER["OTHER_NONLAND_PERMANENT"]
            ),
            SpellModeSpec(18554, "sublime_copy", TARGET_FILTER["FRIENDLY_CREATURE"]),
            SpellModeSpec(3025, "sublime_draw", TARGET_FILTER["PLAYER"]),
        ),
        minimum=1,
        maximum=5,
    ),
    programs=tuple(
        EffectProgram(name, ((OP[operation], amount, 0), (OP["END"], 0, 0)))
        for name, operation, amount in (
            ("sublime_counter_spell", "COUNTER_TARGET_SPELL", 0),
            ("sublime_counter_ability", "COUNTER_TARGET_SPELL", 0),
            ("sublime_bounce", "RETURN_TARGET_OWNER_HAND", 0),
            ("sublime_copy", "COPY_TARGET_TOKEN", 0),
            ("sublime_draw", "DRAW_TARGET_PLAYER", 1),
        )
    ),
)
