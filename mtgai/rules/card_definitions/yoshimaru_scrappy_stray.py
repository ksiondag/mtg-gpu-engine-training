"""Yoshimaru composes two-role fight and unrestricted nonlegendary counter."""

from mtgai.rules.ability_specs import TargetRolesSpec, TriggerSpec
from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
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
    definition=106514,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "yoshimaru_fight", ((OP["FIGHT_TARGETS"], 0, 0), (OP["END"], 0, 0))
        ),
        EffectProgram(
            "scrappy_stray_counter",
            ((OP["ADD_TARGET_COUNTER"], F["counters"], 1), (OP["END"], 0, 0)),
        ),
    ),
    triggers=(
        TriggerSpec(
            208407,
            EVENT["ZONE_CHANGED"],
            "yoshimaru_fight",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
            target_roles=TargetRolesSpec(
                TARGET_FILTER["OTHER_CONTROLLED_CREATURE"],
                TARGET_FILTER["OPPONENT_CREATURE"] | TARGET_FLAG["OPTIONAL"],
            ),
        ),
    ),
    activations=(
        ActivationSpec(
            208408,
            ZONE["battlefield"],
            "{6}",
            "scrappy_stray_counter",
            target_filter=TARGET_FILTER["CREATURE"] | TARGET_FLAG["NONLEGENDARY"],
        ),
    ),
)
