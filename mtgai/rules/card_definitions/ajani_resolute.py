"""Resolute composes typed life counters, token entry and a persistent emblem."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram, LoyaltyAbilitySpec
from mtgai.rules.schema import CARD_KIND, EVENT, OP, RELATION, F

SPEC = CardSpec(
    definition=106440,
    kind=CARD_KIND["PLANESWALKER"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "resolute_loyalty",
            ((OP["ADD_COUNTER"], F["loyalty"], 1), (OP["END"], 0, 0)),
        ),
        EffectProgram(
            "resolute_life", ((OP["GAIN_CONTROLLER"], 1, 0), (OP["END"], 0, 0))
        ),
        EffectProgram(
            "resolute_pridemate", ((OP["CREATE_TOKENS"], 106552, 1), (OP["END"], 0, 0))
        ),
        EffectProgram(
            "resolute_emblem",
            ((OP["CREATE_CREATURE_BOOST_EMBLEM"], 1652, 2), (OP["END"], 0, 0)),
        ),
    ),
    triggers=(
        TriggerSpec(
            208300,
            EVENT["LIFE_GAINED"],
            "resolute_loyalty",
            relation=RELATION["CONTROLLER"],
        ),
    ),
    loyalty_abilities=(
        LoyaltyAbilitySpec(208301, 0, "resolute_life"),
        LoyaltyAbilitySpec(208302, -4, "resolute_pridemate"),
        LoyaltyAbilitySpec(208303, -10, "resolute_emblem"),
    ),
)
