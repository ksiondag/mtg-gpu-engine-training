"""Budding Insurgent composes self-sacrifice and remembered target traits."""

from mtgai.rules.ability_specs import SelfSacrificeCostSpec
from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.programs import Label
from mtgai.rules.schema import (
    CARD_KIND,
    CARD_TYPE,
    KEYWORD,
    OP,
    TARGET_FILTER,
    TARGET_INFORMATION,
    TARGET_TRAIT,
    ZONE,
)

SPEC = CardSpec(
    definition=106332,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["VIGILANCE"],
    activations=(
        ActivationSpec(
            208189,
            ZONE["battlefield"],
            "",
            "budding_insurgent_destroy",
            target_filter=TARGET_FILTER["ARTIFACT_OR_ENCHANTMENT"],
            source_move_to=ZONE["graveyard"],
            self_sacrifice=SelfSacrificeCostSpec("creature"),
            sorcery_only=True,
        ),
    ),
    programs=(
        EffectProgram(
            "budding_insurgent_destroy",
            (
                (
                    OP["CAPTURE_TARGET"],
                    CARD_TYPE["ENCHANTMENT"],
                    TARGET_TRAIT["LEGENDARY"],
                ),
                (OP["DESTROY_TARGET"], TARGET_INFORMATION["SNAPSHOT"], 0),
                (
                    OP["READ_SNAPSHOT_TRAITS"],
                    CARD_TYPE["ENCHANTMENT"],
                    TARGET_TRAIT["LEGENDARY"],
                ),
                (OP["BRANCH"], "draw", "done"),
                Label("draw"),
                (OP["DRAW_CONTROLLER"], 0, 0),
                Label("done"),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
