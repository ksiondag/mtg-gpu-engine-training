"""Guiding Hydra: X-entry replacement and optional source-counter distribution."""

from mtgai.rules.ability_specs import EntryCountersSpec, TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.programs import Label
from mtgai.rules.schema import CARD_KIND, EVENT, OP, RELATION, STEP, F

SPEC = CardSpec(
    definition=106236,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    entry_counters=(EntryCountersSpec(76885, F["counters"], 0, chosen_x=True),),
    triggers=(
        TriggerSpec(
            208094,
            EVENT["PHASE_BEGAN"],
            "hydra_optional_distribution",
            turn_step=STEP["BEGIN_COMBAT"],
            relation=RELATION["CONTROLLER"],
        ),
    ),
    programs=(
        EffectProgram(
            "hydra_optional_distribution",
            (
                (OP["MAY_PAY_SOURCE_COUNTER"], F["counters"], 1),
                (OP["BRANCH"], "pay", "done"),
                Label("pay"),
                (OP["PAY_SOURCE_COUNTER_OTHER_CREATURES"], F["counters"], 1),
                Label("done"),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
