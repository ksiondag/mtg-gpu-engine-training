"""Bloombrute composes a limited life-gain draw and a targeted keyword grant."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import (
    CARD_KIND,
    EVENT,
    KEYWORD,
    OP,
    RELATION,
    TARGET_FILTER,
    ZONE,
)

SPEC = CardSpec(
    definition=106359,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "bloombrute_draw",
            (
                (OP["DRAW_CONTROLLER"], 0, 0),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "bloombrute_keywords",
            (
                (
                    OP["GRANT_TARGET_KEYWORDS"],
                    KEYWORD["TRAMPLE"] | KEYWORD["LIFELINK"],
                    0,
                ),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            ability=208222,
            event=EVENT["LIFE_GAINED"],
            program="bloombrute_draw",
            relation=RELATION["CONTROLLER"],
            per_turn_limit=1,
        ),
    ),
    activations=(
        ActivationSpec(
            ability=208223,
            source_zone=ZONE["battlefield"],
            cost="{4}{G}{W}",
            program="bloombrute_keywords",
            target_filter=TARGET_FILTER["CREATURE"],
        ),
    ),
)
