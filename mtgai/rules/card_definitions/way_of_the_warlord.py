"""Full Warlord composes empower, ordinary loyalty and independent damage roles."""

from mtgai.rules.ability_specs import (
    GrantedLoyaltySpec,
    StaticAbilitySpec,
    TargetRolesSpec,
    TriggerSpec,
)
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import (
    CARD_KIND,
    EVENT,
    OP,
    PREDICATE,
    STATIC_RULE,
    TARGET_FILTER,
    TARGET_FLAG,
    TARGET_ROLE,
    ZONE,
)

SPEC = CardSpec(
    definition=106500,
    kind=CARD_KIND["ENCHANTMENT"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "warlord_empower", ((OP["EMPOWER"], 106555, 5), (OP["END"], 0, 0))
        ),
        EffectProgram(
            "warlord_damage",
            (
                (OP["DAMAGE_TARGET"], 2, TARGET_ROLE["ALL"]),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            208320,
            EVENT["ZONE_CHANGED"],
            "warlord_empower",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
    statics=(
        StaticAbilitySpec(
            208388,
            STATIC_RULE["CONTROLLED_PLANESWALKERS_GRANTED_LOYALTY"],
            granted_loyalty=GrantedLoyaltySpec(
                208387,
                -4,
                "warlord_damage",
                "This planeswalker deals 2 damage to up to one target creature or planeswalker and 2 damage to target player.",
                target_roles=TargetRolesSpec(
                    TARGET_FILTER["CREATURE_OR_PLANESWALKER"] | TARGET_FLAG["OPTIONAL"],
                    TARGET_FILTER["PLAYER"],
                ),
            ),
        ),
    ),
)
