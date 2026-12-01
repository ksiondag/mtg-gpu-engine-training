"""Voxmancer shares the existing upkeep re-preparation composition."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, PreparationSpec
from mtgai.rules.schema import CARD_KIND, CONDITION, EVENT, RELATION, STEP

SPEC = CardSpec(
    definition=106391,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    preparation=PreparationSpec(face=106392),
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
)
