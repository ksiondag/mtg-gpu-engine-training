"""Full Garruk composes loyalty, grouped choices and live death replacement."""

from mtgai.rules.ability_specs import StaticAbilitySpec
from mtgai.rules.card_specs import CardSpec, EffectProgram, LoyaltyAbilitySpec
from mtgai.rules.programs import Label
from mtgai.rules.schema import (
    CARD_KIND,
    CARD_TYPE,
    OP,
    STATIC_RULE,
    TARGET_FILTER,
    TARGET_FLAG,
)

SPEC = CardSpec(
    definition=106474,
    kind=CARD_KIND["PLANESWALKER"],
    program="permanent_spell",
    statics=(StaticAbilitySpec(145252, STATIC_RULE["OPPONENT_CREATURE_DIES_EXILE"]),),
    loyalty_abilities=(
        LoyaltyAbilitySpec(
            208351,
            2,
            "garruk_shrink",
            target_filter=TARGET_FILTER["CREATURE"] | TARGET_FLAG["OPTIONAL"],
        ),
        LoyaltyAbilitySpec(208352, -2, "garruk_sacrifice"),
        LoyaltyAbilitySpec(208353, -3, "garruk_discard"),
    ),
    programs=(
        EffectProgram(
            "garruk_shrink",
            (
                (OP["MODIFY_TARGET_UNTIL_NEXT_TURN"], -4, -1),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "garruk_sacrifice",
            (
                (OP["EACH_PLAYER_SACRIFICE_TYPE"], CARD_TYPE["CREATURE"], 0),
                (OP["BRANCH"], "beast", "done"),
                Label("beast"),
                (OP["CREATE_TOKENS"], 106558, 1),
                Label("done"),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "garruk_discard",
            (
                (OP["DISCARD_OPPONENT_GROUP"], 2, 0),
                (OP["DISCARD_NONLAND_COUNT_PREDICATE"], 2, 1),
                (OP["BRANCH"], "draw", "done"),
                Label("draw"),
                (OP["DRAW_CONTROLLER"], 0, 0),
                Label("done"),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
