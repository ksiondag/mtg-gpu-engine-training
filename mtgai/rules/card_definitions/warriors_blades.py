"""Complete Blades composes ETB damage/life, equipped stats and reduced equip."""

from mtgai.rules.ability_specs import (
    EquippedStatsSpec,
    StaticAbilitySpec,
    TargetCounterCostReductionSpec,
    TriggerSpec,
)
from mtgai.rules.card_specs import CardSpec, EffectProgram, EquipAbilitySpec
from mtgai.rules.schema import (
    CARD_KIND,
    EVENT,
    OP,
    PREDICATE,
    STATIC_RULE,
    TARGET_FILTER,
    ZONE,
    F,
)

SPEC = CardSpec(
    definition=106406,
    kind=CARD_KIND["ARTIFACT"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "blades_entry_damage_life",
            (
                (OP["DAMAGE_TARGET"], 3, 0),
                (OP["GAIN_CONTROLLER"], 3, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            133236,
            EVENT["ZONE_CHANGED"],
            "blades_entry_damage_life",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
            target_filter=TARGET_FILTER["ANY_TARGET"],
        ),
    ),
    statics=(
        StaticAbilitySpec(
            2848,
            STATIC_RULE["EQUIPPED_CREATURE_STATS"],
            equipped_stats=EquippedStatsSpec(2, 1),
        ),
    ),
    equip_abilities=(
        EquipAbilitySpec(
            208280,
            "{3}",
            target_counter_reduction=TargetCounterCostReductionSpec(F["counters"]),
        ),
    ),
)
