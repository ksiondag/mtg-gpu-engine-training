"""Edgar composes flash, turn activity and current counter-qualified recipients."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, CONDITION, EVENT, OP, RELATION, STEP, ZONE, F

SPEC = CardSpec(
    definition=106502,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    flash=True,
    triggers=(
        TriggerSpec(
            208390,
            EVENT["PHASE_BEGAN"],
            "edgar_end_counters",
            turn_step=STEP["END"],
            relation=RELATION["CONTROLLER"],
            condition=CONDITION["CONTROLLER_CAST_NO_SPELL"],
        ),
    ),
    activations=(
        ActivationSpec(208391, ZONE["battlefield"], "{4}{G}", "edgar_cohort_counters"),
    ),
    programs=(
        EffectProgram(
            "edgar_end_counters",
            ((OP["ADD_COUNTER"], F["counters"], 2), (OP["END"], 0, 0)),
        ),
        EffectProgram(
            "edgar_cohort_counters",
            (
                (OP["ADD_COUNTERED_CONTROLLER_CREATURE_COUNTERS"], 1, 1),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
