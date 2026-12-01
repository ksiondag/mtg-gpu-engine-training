"""Upkeep re-preparation composes an intervening-if and shared source operation."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram, PreparationSpec
from mtgai.rules.schema import CARD_KIND, CONDITION, EVENT, OP, RELATION, STEP

SPEC = CardSpec(
    definition=106409,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    preparation=PreparationSpec(face=106410),
    triggers=(
        TriggerSpec(
            208250,
            EVENT["PHASE_BEGAN"],
            "upkeep_prepare_source",
            turn_step=STEP["UPKEEP"],
            relation=RELATION["CONTROLLER"],
            condition=CONDITION["SOURCE_NOT_PREPARED"],
        ),
    ),
    programs=(
        EffectProgram(
            "upkeep_prepare_source", ((OP["PREPARE_SOURCE"], 0, 0), (OP["END"], 0, 0))
        ),
    ),
)
