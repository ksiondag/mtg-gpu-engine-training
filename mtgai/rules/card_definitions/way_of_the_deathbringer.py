"""A live loyalty grant composes optional resolution sacrifice and a Beast."""

from mtgai.rules.ability_specs import GrantedLoyaltySpec, StaticAbilitySpec, TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.programs import Label
from mtgai.rules.schema import (
    CARD_KIND,
    CARD_TYPE,
    EVENT,
    OP,
    PREDICATE,
    STATIC_RULE,
    ZONE,
)

SPEC = CardSpec(
    definition=106483,
    kind=CARD_KIND["ENCHANTMENT"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "deathbringer_empower",
            ((OP["EMPOWER"], 106555, 5), (OP["END"], 0, 0)),
        ),
        EffectProgram(
            "deathbringer_sacrifice_beast",
            (
                (OP["MAY_SACRIFICE_CONTROLLED_TYPE"], CARD_TYPE["CREATURE"], 0),
                (OP["BRANCH"], "paid", "done"),
                Label("paid"),
                (OP["CREATE_TOKENS"], 106558, 1),
                Label("done"),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            208320,
            EVENT["ZONE_CHANGED"],
            "deathbringer_empower",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
    statics=(
        StaticAbilitySpec(
            208368,
            STATIC_RULE["CONTROLLED_PLANESWALKERS_GRANTED_LOYALTY"],
            granted_loyalty=GrantedLoyaltySpec(
                208367,
                -2,
                "deathbringer_sacrifice_beast",
                "You may sacrifice a creature. If you do, create a 4/4 green Beast creature token with trample.",
            ),
        ),
    ),
)
