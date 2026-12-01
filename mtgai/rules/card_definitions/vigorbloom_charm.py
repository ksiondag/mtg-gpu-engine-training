"""Vigorbloom Charm composes protection, draw/life, and ordered counter/fight."""

from mtgai.rules.ability_specs import TargetRolesSpec
from mtgai.rules.card_specs import (
    CardSpec,
    EffectProgram,
    SpellModeSpec,
    SpellModesSpec,
)
from mtgai.rules.schema import CARD_KIND, KEYWORD, OP, TARGET_FILTER, F

SPEC = CardSpec(
    definition=106402,
    kind=CARD_KIND["INSTANT"],
    program="vigorbloom_protection",
    spell_modes=SpellModesSpec(
        208277,
        (
            SpellModeSpec(
                176535, "vigorbloom_protection", TARGET_FILTER["FRIENDLY_PERMANENT"]
            ),
            SpellModeSpec(208275, "vigorbloom_draw_life"),
            SpellModeSpec(
                208276,
                "vigorbloom_counter_fight",
                target_roles=TargetRolesSpec(
                    TARGET_FILTER["FRIENDLY_CREATURE"],
                    TARGET_FILTER["OPPONENT_CREATURE"],
                ),
            ),
        ),
    ),
    programs=(
        EffectProgram(
            "vigorbloom_protection",
            (
                (
                    OP["GRANT_TARGET_KEYWORDS"],
                    KEYWORD["HEXPROOF"] | KEYWORD["INDESTRUCTIBLE"],
                    0,
                ),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "vigorbloom_draw_life",
            (
                (OP["DRAW_CONTROLLER"], 1, 0),
                (OP["GAIN_CONTROLLER"], 3, 0),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "vigorbloom_counter_fight",
            (
                (OP["ADD_TARGET_COUNTER"], F["counters"], 1),
                (OP["FIGHT_TARGETS"], 0, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
