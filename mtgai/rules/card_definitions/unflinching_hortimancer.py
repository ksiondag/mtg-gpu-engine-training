"""Hortimancer composes source counters and the shared ward-one program."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, OP, PREDICATE, RELATION, F

SPEC = CardSpec(
    definition=106248,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "hortimancer_counter",
            ((OP["ADD_COUNTER"], F["counters"], 1), (OP["END"], 0, 0)),
        ),
        EffectProgram(
            "ward_one", ((OP["COUNTER_UNLESS_PAY_GENERIC"], 1, 1), (OP["END"], 0, 0))
        ),
    ),
    triggers=(
        TriggerSpec(
            92970,
            EVENT["LIFE_GAINED"],
            "hortimancer_counter",
            relation=RELATION["CONTROLLER"],
        ),
        TriggerSpec(
            143868,
            EVENT["BECOMES_TARGET"],
            "ward_one",
            relation=RELATION["OPPONENT"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
)
