"""Full Cutting Glare printing composes live land condition and duel token creation."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import (
    CARD_KIND,
    CONDITION,
    EVENT,
    KEYWORD,
    OP,
    PREDICATE,
    TARGET_FILTER,
    TARGET_INFORMATION,
    ZONE,
)

SPEC = CardSpec(
    definition=106523,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["DEATHTOUCH"],
    triggers=(
        TriggerSpec(
            208421,
            EVENT["ZONE_CHANGED"],
            "cutting_glare_destroy_treasure",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
            condition=CONDITION["CONTROLLER_LANDS_AT_LEAST"],
            condition_min=6,
            target_filter=TARGET_FILTER["OPPONENT_PERMANENT"],
        ),
    ),
    programs=(
        EffectProgram(
            "cutting_glare_destroy_treasure",
            (
                (OP["DESTROY_TARGET"], TARGET_INFORMATION["CURRENT"], 0),
                (OP["CREATE_OPPONENT_TOKENS"], 106565, 1),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
