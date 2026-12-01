"""Pia's token and one resolution-time artifact count compose shared effects."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import (
    CARD_KIND,
    CARD_TYPE,
    EVENT,
    OP,
    PREDICATE,
    TARGET_FILTER,
    ZONE,
)

SPEC = CardSpec(
    definition=106495,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    triggers=(
        TriggerSpec(
            102214,
            EVENT["ZONE_CHANGED"],
            "pia_thopter",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
    activations=(
        ActivationSpec(
            208382,
            ZONE["battlefield"],
            "{5}{R}",
            "pia_artifact_boost",
            target_filter=TARGET_FILTER["CREATURE"],
        ),
    ),
    programs=(
        EffectProgram(
            "pia_thopter", ((OP["CREATE_TOKENS"], 106564, 1), (OP["END"], 0, 0))
        ),
        EffectProgram(
            "pia_artifact_boost",
            (
                (OP["COUNT_CONTROLLER_TYPE"], CARD_TYPE["ARTIFACT"], 0),
                (OP["MODIFY_TARGET_VALUE"], 0, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
