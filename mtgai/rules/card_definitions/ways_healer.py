"""Complete Way entry Empower and controlled-planeswalker loyalty grant."""

from mtgai.rules.ability_specs import GrantedLoyaltySpec, StaticAbilitySpec, TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, LOOK, OP, PREDICATE, STATIC_RULE, ZONE

SPEC = CardSpec(
    definition=106452,
    kind=CARD_KIND["ENCHANTMENT"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "ways_healer_empower", ((OP["EMPOWER"], 106555, 5), (OP["END"], 0, 0))
        ),
        EffectProgram(
            "ways_healer_granted_loyalty",
            (
                (OP["CREATE_TOKENS"], 106551, 1),
                (OP["LOOK_ONE"], LOOK["SURVEIL"], 1),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            208320,
            EVENT["ZONE_CHANGED"],
            "ways_healer_empower",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
    statics=(
        StaticAbilitySpec(
            208322,
            STATIC_RULE["CONTROLLED_PLANESWALKERS_GRANTED_LOYALTY"],
            granted_loyalty=GrantedLoyaltySpec(
                208321,
                -2,
                "ways_healer_granted_loyalty",
                "Create a 2/2 colorless Wizard Soldier creature token named Cadet. Surveil 1.",
            ),
        ),
    ),
)
