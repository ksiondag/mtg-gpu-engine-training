"""Full Confidant printing, using actual turn gain and the local surveil result."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import (
    CARD_KIND,
    CONDITION,
    EFFECT_AMOUNT,
    EVENT,
    KEYWORD,
    LOOK,
    OP,
    RELATION,
    STEP,
)

SPEC = CardSpec(
    definition=106230,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["LIFELINK"],
    programs=(
        EffectProgram(
            "confidant_surveil_return",
            (
                (OP["LOOK_ONE"], LOOK["SURVEIL"], 1),
                (
                    OP["RETURN_SURVEILLED_MANA_VALUE"],
                    EFFECT_AMOUNT["LIFE_GAINED_THIS_TURN"],
                    0,
                ),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            208086,
            EVENT["PHASE_BEGAN"],
            "confidant_surveil_return",
            turn_step=STEP["END"],
            relation=RELATION["CONTROLLER"],
            condition=CONDITION["CONTROLLER_GAINED_LIFE"],
        ),
    ),
)
