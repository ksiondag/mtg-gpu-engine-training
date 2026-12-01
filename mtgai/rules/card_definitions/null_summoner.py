"""Cast-qualified hand exile and live linked threshold permission."""

from mtgai.rules.ability_specs import StaticAbilitySpec, TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import (
    CARD_KIND,
    CONDITION,
    EVENT,
    OP,
    PREDICATE,
    STATIC_RULE,
    TARGET_FILTER,
    ZONE,
)

SPEC = CardSpec(
    definition=106380,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    statics=(
        StaticAbilitySpec(
            208249, STATIC_RULE["LINKED_EXILE_CAST"], linked_exile_minimum=7
        ),
    ),
    triggers=(
        TriggerSpec(
            ability=208248,
            event=EVENT["ZONE_CHANGED"],
            program="null_summoner_exile",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
            condition=CONDITION["SOURCE_CAST_BY_CONTROLLER"],
            target_filter=TARGET_FILTER["OPPONENT_PLAYER"],
        ),
    ),
    programs=(
        EffectProgram(
            "null_summoner_exile",
            (
                (OP["REVEAL_TARGET_HAND"], 0, 0),
                (OP["CHOOSE_TARGET_HAND_EXILE"], 208249, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
