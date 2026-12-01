"""Live additive counter replacement and ordinary paid legendary-creature activation."""

from mtgai.rules.ability_specs import StaticAbilitySpec
from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import (
    CARD_KIND,
    OP,
    RELATION,
    STATIC_RULE,
    TARGET_FILTER,
    ZONE,
    F,
)
from mtgai.rules.target_filters import with_legendary

SPEC = CardSpec(
    definition=106454,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "yoshimaru_counter",
            ((OP["ADD_TARGET_COUNTER"], F["counters"], 1), (OP["END"], 0, 0)),
        ),
    ),
    statics=(
        StaticAbilitySpec(
            21919,
            STATIC_RULE["CONTROLLER_CREATURE_EXTRA_PLUS_COUNTER"],
            relation=RELATION["CONTROLLER"],
            creature=1,
            counter_bonus=1,
        ),
    ),
    activations=(
        ActivationSpec(
            208324,
            ZONE["battlefield"],
            "{6}",
            "yoshimaru_counter",
            target_filter=with_legendary(TARGET_FILTER["CREATURE"]),
        ),
    ),
)
