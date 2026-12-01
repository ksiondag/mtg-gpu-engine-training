"""Full Memorial composes live token layers, purpose-tagged mana and hand damage."""

from mtgai.rules.ability_specs import CreatureTokenStatsSpec, StaticAbilitySpec
from mtgai.rules.card_specs import (
    ActivationSpec,
    CardSpec,
    EffectProgram,
    TapManaAbilitySpec,
)
from mtgai.rules.schema import (
    CARD_KIND,
    KEYWORD,
    MANA_RESTRICTION,
    OP,
    STATIC_RULE,
    TARGET_FILTER,
    ZONE,
)

SPEC = CardSpec(
    definition=106443,
    kind=CARD_KIND["ARTIFACT"],
    program="permanent_spell",
    statics=(
        StaticAbilitySpec(
            208306,
            STATIC_RULE["CONTROLLER_CREATURE_TOKEN_STATS"],
            creature_token_stats=CreatureTokenStatsSpec(1, 0, KEYWORD["VIGILANCE"]),
        ),
    ),
    mana_abilities=(
        TapManaAbilitySpec(
            208307,
            color_choices=31,
            restriction=MANA_RESTRICTION["PLANESWALKER_SPELL"],
        ),
    ),
    activations=(
        ActivationSpec(
            208308,
            ZONE["hand"],
            "{1}{W}",
            "memorial_combat_damage",
            target_filter=TARGET_FILTER["ATTACKING_OR_BLOCKING_CREATURE"],
            source_move_to=ZONE["graveyard"],
        ),
    ),
    programs=(
        EffectProgram(
            "memorial_combat_damage",
            ((OP["DAMAGE_TARGET"], 4, 0), (OP["END"], 0, 0)),
        ),
    ),
)
