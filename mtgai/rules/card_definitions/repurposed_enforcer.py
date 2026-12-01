"""Repurposed Enforcer composes an attack trigger, current-set count and Empower."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, OP, PREDICATE

SPEC = CardSpec(
    definition=106244,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "enforcer_count_empower",
            (
                (OP["COUNT_CONTROLLER_CREATURES"], 0, 0),
                (OP["EMPOWER_VALUE"], 106555, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            ability=208100,
            event=EVENT["ATTACK_DECLARED"],
            program="enforcer_count_empower",
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
)
