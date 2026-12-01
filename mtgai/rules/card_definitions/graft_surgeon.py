"""Graft Surgeon composes fixed entry counters and CR122.8 source-LKI copying."""

from mtgai.rules.ability_specs import EntryCountersSpec, TriggerSpec
from mtgai.rules.card_specs import CardSpec
from mtgai.rules.schema import (
    CARD_KIND,
    EVENT,
    PREDICATE,
    TARGET_FILTER,
    TARGET_FLAG,
    ZONE,
    F,
)

SPEC = CardSpec(
    definition=106235,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    entry_counters=(EntryCountersSpec(90859, F["counters"], 1),),
    triggers=(
        TriggerSpec(
            208093,
            EVENT["ZONE_CHANGED"],
            "copy_source_counters_target",
            from_zone=ZONE["battlefield"],
            to_zone=ZONE["graveyard"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
            target_filter=TARGET_FILTER["FRIENDLY_CREATURE"] | TARGET_FLAG["OPTIONAL"],
        ),
    ),
)
