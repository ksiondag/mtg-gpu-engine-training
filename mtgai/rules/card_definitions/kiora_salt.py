"""Full Kiora, using player history, attack targets and live grants."""

from mtgai.rules.ability_specs import GrantedLoyaltySpec, StaticAbilitySpec, TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import (
    CARD_KIND,
    CONDITION,
    EVENT,
    OP,
    PREDICATE,
    RELATION,
    STATIC_RULE,
    TARGET_FILTER,
)

SPEC = CardSpec(
    definition=106518,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "kiora_salt_attack",
            (
                (OP["UNTAP_TARGET"], 0, 0),
                (OP["TARGET_CANT_BE_BLOCKED"], 0, 0),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "kiora_salt_granted_loyalty",
            ((OP["CREATE_TOKENS"], 106556, 1), (OP["END"], 0, 0)),
        ),
    ),
    triggers=(
        TriggerSpec(
            208838,
            EVENT["ATTACK_DECLARED"],
            "kiora_salt_attack",
            relation=RELATION["CONTROLLER"],
            predicate=PREDICATE["PLAYER_ATTACKS"],
            condition=CONDITION["CONTROLLER_ACTIVATED_LOYALTY"],
            target_filter=TARGET_FILTER["ATTACKING_CREATURE"],
        ),
    ),
    statics=(
        StaticAbilitySpec(
            208415,
            STATIC_RULE["CONTROLLED_PLANESWALKERS_GRANTED_LOYALTY"],
            granted_loyalty=GrantedLoyaltySpec(
                208414,
                -8,
                "kiora_salt_granted_loyalty",
                "Create an 8/8 blue Leviathan creature token with hexproof.",
            ),
        ),
    ),
)
