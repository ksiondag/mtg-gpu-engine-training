"""Hunter's Axe composes equipped power, a creature-owned choice and ordinary equip."""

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
    definition=106343,
    kind=CARD_KIND["ARTIFACT"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "axe_attack_keyword",
            (
                (
                    OP["CHOOSE_SOURCE_KEYWORD"],
                    KEYWORD["TRAMPLE"] | KEYWORD["DEATHTOUCH"],
                    0,
                ),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            ability=208203,
            event=EVENT["ATTACK_DECLARED"],
            program="axe_attack_keyword",
            predicate=PREDICATE["SOURCE_SUBJECT"],
            source_binding=SOURCE_BINDING["EQUIPPED_CREATURE"],
            granting_ability=208204,
        ),
    ),
    statics=(
        StaticAbilitySpec(
            ability=208204,
            rule=STATIC_RULE["EQUIPPED_CREATURE_STATS"],
            equipped_stats=EquippedStatsSpec(2, 0),
        ),
    ),
    equip_abilities=(EquipAbilitySpec(ability=1319, cost="{2}"),),
)
