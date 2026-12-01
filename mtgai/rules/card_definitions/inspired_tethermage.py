"""Tethermage composes positive loyalty placement, counter placer and self counters."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, OP, PREDICATE, RELATION, ZONE, F

SPEC = CardSpec(
    definition=106344,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "tethermage_counter",
            (
                (OP["ADD_COUNTER"], F["counters"], 1),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            ability=208205,
            event=EVENT["LOYALTY_CHANGED"],
            program="tethermage_counter",
            relation=RELATION["ACTOR_CONTROLLER"],
            predicate=PREDICATE["POSITIVE_AMOUNT"],
        ),
    ),
    activations=(
        ActivationSpec(
            ability=208206,
            source_zone=ZONE["battlefield"],
            cost="{6}",
            program="empower_jace_two",
        ),
    ),
)
