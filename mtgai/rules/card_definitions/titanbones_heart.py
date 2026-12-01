"""Titanbones composes positive life-gain counters and an own-discard trigger."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import (
    CARD_KIND,
    EVENT,
    KEYWORD,
    OP,
    PREDICATE,
    RELATION,
    ZONE,
    F,
)

SPEC = CardSpec(
    definition=106511,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["REACH"],
    programs=(
        EffectProgram(
            "titanbones_grow",
            ((OP["ADD_COUNTER"], F["counters"], 2), (OP["END"], 0, 0)),
        ),
        EffectProgram(
            "titanbones_discard_gain",
            ((OP["GAIN_CONTROLLER"], 3, 0), (OP["END"], 0, 0)),
        ),
    ),
    triggers=(
        TriggerSpec(
            133300,
            EVENT["LIFE_GAINED"],
            "titanbones_grow",
            relation=RELATION["CONTROLLER"],
            predicate=PREDICATE["POSITIVE_AMOUNT"],
        ),
        TriggerSpec(
            208402,
            EVENT["DISCARDED"],
            "titanbones_discard_gain",
            source_zone=ZONE["hand"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
)
