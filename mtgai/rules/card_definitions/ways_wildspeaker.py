"""Complete Way entry Empower and controlled-planeswalker loyalty grant."""

from mtgai.rules.ability_specs import GrantedLoyaltySpec, StaticAbilitySpec, TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, OP, PREDICATE, STATIC_RULE, ZONE

SPEC = CardSpec(
    definition=106513,
    kind=CARD_KIND["ENCHANTMENT"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "ways_wildspeaker_empower", ((OP["EMPOWER"], 106555, 7), (OP["END"], 0, 0))
        ),
        EffectProgram(
            "ways_wildspeaker_granted_loyalty",
            (
                (OP["CREATE_TOKENS"], 106558, 1),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            208404,
            EVENT["ZONE_CHANGED"],
            "ways_wildspeaker_empower",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
    statics=(
        StaticAbilitySpec(
            208406,
            STATIC_RULE["CONTROLLED_PLANESWALKERS_GRANTED_LOYALTY"],
            granted_loyalty=GrantedLoyaltySpec(
                208405,
                -4,
                "ways_wildspeaker_granted_loyalty",
                "Create a 4/4 green Beast creature token with trample.",
            ),
        ),
    ),
)
