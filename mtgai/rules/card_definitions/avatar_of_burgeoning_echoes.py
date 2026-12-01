"""Own land entry empowers Jace; current walkers gain one targeted loyalty ability."""

from mtgai.rules.ability_specs import (
    EventEntryTypesSpec,
    GrantedLoyaltySpec,
    StaticAbilitySpec,
    TriggerSpec,
)
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import (
    CARD_KIND,
    CARD_TYPE,
    EVENT,
    OP,
    RELATION,
    STATIC_RULE,
    TARGET_FILTER,
    ZONE,
    F,
)

SPEC = CardSpec(
    definition=106357,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "avatar_burgeoning_landfall",
            ((OP["EMPOWER"], 106555, 2), (OP["END"], 0, 0)),
        ),
        EffectProgram(
            "avatar_burgeoning_counters",
            (
                (OP["COUNT_CONTROLLER_TYPE"], CARD_TYPE["LAND"], 0),
                (OP["ADD_TARGET_COUNTER_VALUE"], F["counters"], 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            208218,
            EVENT["ZONE_CHANGED"],
            "avatar_burgeoning_landfall",
            to_zone=ZONE["battlefield"],
            relation=RELATION["CONTROLLER"],
            entry_types=EventEntryTypesSpec(CARD_TYPE["LAND"]),
        ),
    ),
    statics=(
        StaticAbilitySpec(
            208220,
            STATIC_RULE["CONTROLLED_PLANESWALKERS_GRANTED_LOYALTY"],
            granted_loyalty=GrantedLoyaltySpec(
                208219,
                -10,
                "avatar_burgeoning_counters",
                "Put a +1/+1 counter on target creature for each land you control.",
                target_filter=TARGET_FILTER["CREATURE"],
            ),
        ),
    ),
)
