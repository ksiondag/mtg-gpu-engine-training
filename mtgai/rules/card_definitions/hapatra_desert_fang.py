"""Exact Desert Fang printing; duel opponent selector composes general counter rules."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import (
    CARD_KIND,
    EVENT,
    OP,
    PREDICATE,
    TARGET_FILTER,
    TARGET_FLAG,
    ZONE,
    F,
)

SPEC = CardSpec(
    definition=106516,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "hapatra_graveyard_counters",
            (
                (OP["READ_CONTROLLER_GRAVEYARD_MAX_MANA_VALUE"], 0, 0),
                (OP["ADD_TARGET_COUNTER_VALUE"], F["minus_counters"], 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            208411,
            EVENT["ZONE_CHANGED"],
            "hapatra_graveyard_counters",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
            target_filter=TARGET_FILTER["OPPONENT_CREATURE"] | TARGET_FLAG["OPTIONAL"],
        ),
    ),
)
