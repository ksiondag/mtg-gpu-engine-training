"""Rampart Hunter composes entry targeting and temporary stats/Deathtouch."""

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
    definition=106289,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["DEATHTOUCH"],
    programs=(
        EffectProgram(
            "rampart_hunter_boost",
            (
                (OP["MODIFY_TARGET"], 2, 2),
                (OP["GRANT_TARGET_KEYWORDS"], KEYWORD["DEATHTOUCH"], 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            208150,
            EVENT["ZONE_CHANGED"],
            "rampart_hunter_boost",
            predicate=PREDICATE["SOURCE_SUBJECT"],
            to_zone=ZONE["battlefield"],
            target_filter=TARGET_FILTER["CREATURE"],
        ),
    ),
)
