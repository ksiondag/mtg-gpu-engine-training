"""Forest entry composes a current other-Forests condition and temporary boost."""

from mtgai.rules.ability_specs import EventEntryTypesSpec, TriggerSpec
from mtgai.rules.card_specs import (
    CardSpec,
    EffectProgram,
    EntryPolicySpec,
    TapManaAbilitySpec,
)
from mtgai.rules.mana_cost import SYMBOLS
from mtgai.rules.schema import (
    BASIC_LAND_TYPE,
    CARD_KIND,
    CARD_TYPE,
    CONDITION,
    ENTRY_POLICY,
    EVENT,
    OP,
    RELATION,
    TARGET_FILTER,
    ZONE,
)

SPEC = CardSpec(
    definition=106432,
    kind=CARD_KIND["LAND"],
    program="permanent_spell",
    entry_policy=EntryPolicySpec(180111, ENTRY_POLICY["TAPPED"]),
    mana_abilities=(TapManaAbilitySpec(1005, color=SYMBOLS["G"]),),
    triggers=(
        TriggerSpec(
            208296,
            EVENT["ZONE_CHANGED"],
            "canopy_forest_boost",
            to_zone=ZONE["battlefield"],
            relation=RELATION["CONTROLLER"],
            entry_types=EventEntryTypesSpec(
                CARD_TYPE["LAND"], basic_land_types=BASIC_LAND_TYPE["FOREST"]
            ),
            condition=CONDITION["CONTROLLER_OTHER_FORESTS_AT_LEAST"],
            condition_min=5,
            target_filter=TARGET_FILTER["FRIENDLY_CREATURE"],
        ),
    ),
    programs=(
        EffectProgram(
            "canopy_forest_boost", ((OP["MODIFY_TARGET"], 3, 3), (OP["END"], 0, 0))
        ),
    ),
)
