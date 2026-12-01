"""Exact FRA Lyra composes draw history and repeating delayed listeners."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.programs import ProgramRef
from mtgai.rules.schema import CARD_KIND, CONDITION, EVENT, KEYWORD, OP, STEP, ZONE

SPEC = CardSpec(
    definition=106462,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["FLYING"],
    triggers=(
        TriggerSpec(
            208338,
            EVENT["PHASE_BEGAN"],
            "lyra_angel",
            turn_step=STEP["END"],
            condition=CONDITION["CONTROLLER_DRAWS_AT_LEAST"],
            condition_min=3,
        ),
    ),
    activations=(
        ActivationSpec(208339, ZONE["battlefield"], "{3}{U}{U}", "lyra_register_draw"),
    ),
    programs=(
        EffectProgram(
            "lyra_angel", ((OP["CREATE_TOKENS"], 106553, 1), (OP["END"], 0, 0))
        ),
        EffectProgram(
            "lyra_register_draw",
            (
                (
                    OP["REGISTER_SOURCE_COMBAT_DRAW"],
                    ProgramRef("lyra_draw_two"),
                    208433,
                ),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "lyra_draw_two",
            (
                (OP["DRAW_CONTROLLER"], 0, 0),
                (OP["DRAW_CONTROLLER"], 0, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
