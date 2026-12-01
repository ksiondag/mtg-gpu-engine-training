"""Full Theorist printing using phase, token, owner-zone and counter services."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram, LoyaltyAbilitySpec
from mtgai.rules.schema import (
    CARD_KIND,
    EVENT,
    OP,
    RELATION,
    STEP,
    TARGET_FILTER,
    TARGET_FLAG,
    ZONE,
    F,
)

SPEC = CardSpec(
    definition=106270,
    kind=CARD_KIND["PLANESWALKER"],
    program="permanent_spell",
    triggers=(
        TriggerSpec(
            208133,
            EVENT["PHASE_BEGAN"],
            "theorist_draw",
            turn_step=STEP["DRAW"],
            relation=RELATION["OPPONENT"],
        ),
    ),
    programs=(
        EffectProgram(
            "theorist_draw", ((OP["DRAW_CONTROLLER"], 0, 0), (OP["END"], 0, 0))
        ),
        EffectProgram(
            "theorist_illusion", ((OP["CREATE_TOKENS"], 106554, 1), (OP["END"], 0, 0))
        ),
        EffectProgram(
            "theorist_bounce",
            ((OP["RETURN_TARGET_OWNER_HAND"], 0, 0), (OP["END"], 0, 0)),
        ),
        EffectProgram(
            "theorist_hand_counters",
            (
                (OP["DRAW_CONTROLLER"], 0, 0),
                (OP["DRAW_CONTROLLER"], 0, 0),
                (OP["DRAW_CONTROLLER"], 0, 0),
                (OP["COUNT_CONTROLLER_ZONE_CARDS"], ZONE["hand"], 1),
                (OP["ADD_CONTROLLER_CREATURE_COUNTERS_VALUE"], F["counters"], 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    loyalty_abilities=(
        LoyaltyAbilitySpec(208134, 1, "theorist_illusion"),
        LoyaltyAbilitySpec(
            208135,
            -2,
            "theorist_bounce",
            target_filter=TARGET_FILTER["OPPONENT_ARTIFACT_OR_CREATURE"]
            | TARGET_FLAG["OPTIONAL"],
        ),
        LoyaltyAbilitySpec(208136, -6, "theorist_hand_counters"),
    ),
)
