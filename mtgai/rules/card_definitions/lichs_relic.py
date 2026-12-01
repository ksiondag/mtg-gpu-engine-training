"""Lich's Relic composes entry/payment/reflexive destruction and ordinary equip."""

from mtgai.rules.ability_specs import EquippedStatsSpec, StaticAbilitySpec, TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram, EquipAbilitySpec
from mtgai.rules.programs import Label, ProgramRef
from mtgai.rules.schema import (
    CARD_KIND,
    EVENT,
    OP,
    PREDICATE,
    STATIC_RULE,
    TARGET_FILTER,
    TARGET_FLAG,
    TARGET_INFORMATION,
    ZONE,
)

SPEC = CardSpec(
    definition=106286,
    kind=CARD_KIND["ARTIFACT"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "relic_entry",
            (
                (OP["MAY_PAY_GENERIC"], 2, 0),
                (OP["BRANCH"], "paid", "done"),
                Label("paid"),
                (OP["QUEUE_REFLEXIVE"], ProgramRef("relic_destroy"), 0),
                Label("done"),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "relic_destroy",
            (
                (
                    OP["REFLEXIVE_ENTRY"],
                    208427,
                    TARGET_FILTER["OPPONENT_CREATURE_OR_PLANESWALKER"]
                    | TARGET_FLAG["OPTIONAL"],
                ),
                (OP["DESTROY_TARGET"], TARGET_INFORMATION["CURRENT"], 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            ability=208147,
            event=EVENT["ZONE_CHANGED"],
            program="relic_entry",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
    statics=(
        StaticAbilitySpec(
            ability=2848,
            rule=STATIC_RULE["EQUIPPED_CREATURE_STATS"],
            equipped_stats=EquippedStatsSpec(2, 1),
        ),
    ),
    equip_abilities=(EquipAbilitySpec(ability=1319, cost="{2}"),),
)
