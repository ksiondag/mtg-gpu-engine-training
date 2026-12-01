"""Medic's Kitesail composes ordinary equip and creature-owned continuous grants."""

from mtgai.rules.ability_specs import EquippedStatsSpec, StaticAbilitySpec, TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram, EquipAbilitySpec
from mtgai.rules.schema import (
    CARD_KIND,
    EVENT,
    KEYWORD,
    OP,
    PREDICATE,
    SOURCE_BINDING,
    STATIC_RULE,
)

SPEC = CardSpec(
    definition=106418,
    kind=CARD_KIND["ARTIFACT"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "kitesail_attack_life", ((OP["GAIN_CONTROLLER"], 1, 0), (OP["END"], 0, 0))
        ),
    ),
    triggers=(
        TriggerSpec(
            ability=189117,
            event=EVENT["ATTACK_DECLARED"],
            program="kitesail_attack_life",
            predicate=PREDICATE["SOURCE_SUBJECT"],
            source_binding=SOURCE_BINDING["EQUIPPED_CREATURE"],
            granting_ability=208290,
        ),
    ),
    statics=(
        StaticAbilitySpec(
            ability=208290,
            rule=STATIC_RULE["EQUIPPED_CREATURE_STATS"],
            equipped_stats=EquippedStatsSpec(1, 0, KEYWORD["FLYING"]),
        ),
    ),
    equip_abilities=(EquipAbilitySpec(ability=1319, cost="{2}"),),
)
