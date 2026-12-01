"""Recollector prepares on either end step after three global creature deaths."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, PreparationSpec
from mtgai.rules.schema import CARD_KIND, CONDITION, EVENT, STEP

SPEC = CardSpec(
    definition=106277,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    preparation=PreparationSpec(face=106278),
    triggers=(
        TriggerSpec(
            208140,
            EVENT["PHASE_BEGAN"],
            "upkeep_prepare_source",
            turn_step=STEP["END"],
            condition=CONDITION["DEATHS_AT_LEAST"],
            condition_min=3,
        ),
    ),
)
