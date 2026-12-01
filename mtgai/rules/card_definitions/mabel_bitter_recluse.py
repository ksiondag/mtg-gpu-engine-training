"""Mabel composes mandatory another targeting with bounded mixed counter removal."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import (
    CARD_KIND,
    EVENT,
    KEYWORD,
    OP,
    PREDICATE,
    TARGET_FILTER,
    ZONE,
)

SPEC = CardSpec(
    definition=106478,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["DEATHTOUCH"],
    programs=(
        EffectProgram(
            "mabel_remove_counters",
            ((OP["REMOVE_TARGET_COUNTERS_UP_TO"], 3, 0), (OP["END"], 0, 0)),
        ),
    ),
    triggers=(
        TriggerSpec(
            ability=208360,
            event=EVENT["ZONE_CHANGED"],
            program="mabel_remove_counters",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
            target_filter=TARGET_FILTER["OTHER_CREATURE_OR_PLANESWALKER"],
        ),
    ),
)
