"""Complete Garruk composes entry power, target roles, tokens and delayed cohorts."""

from mtgai.rules.ability_specs import (
    EventSubjectPowerMinSpec,
    TargetRolesSpec,
    TriggerSpec,
)
from mtgai.rules.card_specs import CardSpec, EffectProgram, LoyaltyAbilitySpec
from mtgai.rules.programs import ProgramRef
from mtgai.rules.schema import (
    CARD_KIND,
    EVENT,
    KEYWORD,
    OP,
    RELATION,
    TARGET_FILTER,
    TARGET_FLAG,
    ZONE,
)

SPEC = CardSpec(
    definition=106504,
    kind=CARD_KIND["PLANESWALKER"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "garruk_entry_draw", ((OP["DRAW_CONTROLLER"], 0, 0), (OP["END"], 0, 0))
        ),
        EffectProgram(
            "garruk_untap_lands",
            (
                (OP["UNTAP_TARGET_ROLE"], 0, 0),
                (OP["UNTAP_TARGET_ROLE"], 1, 0),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "garruk_beast", ((OP["CREATE_TOKENS"], 106558, 1), (OP["END"], 0, 0))
        ),
        EffectProgram(
            "garruk_delayed_attack",
            (
                (
                    OP["REGISTER_OPPONENT_ATTACK_GRANT"],
                    ProgramRef("garruk_attack_cohort"),
                    208395,
                ),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "garruk_attack_cohort",
            ((OP["GRANT_ATTACK_COHORT"], 2, KEYWORD["TRAMPLE"]), (OP["END"], 0, 0)),
        ),
    ),
    triggers=(
        TriggerSpec(
            133162,
            EVENT["ZONE_CHANGED"],
            "garruk_entry_draw",
            to_zone=ZONE["battlefield"],
            creature=1,
            relation=RELATION["CONTROLLER"],
            subject_power_min=EventSubjectPowerMinSpec(4),
        ),
    ),
    loyalty_abilities=(
        LoyaltyAbilitySpec(
            208393,
            2,
            "garruk_untap_lands",
            target_roles=TargetRolesSpec(
                TARGET_FILTER["LAND"] | TARGET_FLAG["OPTIONAL"],
                TARGET_FILTER["LAND"] | TARGET_FLAG["OPTIONAL"],
                distinct=True,
            ),
        ),
        LoyaltyAbilitySpec(208394, -3, "garruk_beast"),
        LoyaltyAbilitySpec(208395, -4, "garruk_delayed_attack"),
    ),
)
