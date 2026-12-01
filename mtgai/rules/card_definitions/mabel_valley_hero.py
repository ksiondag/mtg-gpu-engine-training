"""Own creature entry targets any creature with this turn's entry history."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import (
    CARD_KIND,
    EVENT,
    OP,
    PREDICATE,
    RELATION,
    TARGET_FILTER,
    ZONE,
    F,
)

SPEC = CardSpec(
    definition=106519,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    triggers=(
        TriggerSpec(
            208416,
            EVENT["ZONE_CHANGED"],
            "mabel_entry_counter",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_OR_CREATURE_SUBJECT"],
            relation=RELATION["CONTROLLER"],
            target_filter=TARGET_FILTER["CREATURE_ENTERED_THIS_TURN"],
        ),
    ),
    programs=(
        EffectProgram(
            "mabel_entry_counter",
            ((OP["ADD_TARGET_COUNTER"], F["counters"], 1), (OP["END"], 0, 0)),
        ),
    ),
)
