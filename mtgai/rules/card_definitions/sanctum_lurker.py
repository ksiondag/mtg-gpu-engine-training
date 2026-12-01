"""Empower, the live zero-loyalty SBA exception and recipient-owned loyalty."""

from mtgai.rules.ability_specs import GrantedLoyaltySpec, StaticAbilitySpec, TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, OP, PREDICATE, STATIC_RULE, ZONE

SPEC = CardSpec(
    definition=106293,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "lurker_empower_jace",
            ((OP["EMPOWER"], 106555, 1), (OP["END"], 0, 0)),
        ),
        EffectProgram(
            "lurker_granted_loyalty",
            (
                (OP["DAMAGE_OPPONENT"], 1, 0),
                (OP["GAIN_CONTROLLER"], 1, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            208154,
            EVENT["ZONE_CHANGED"],
            "lurker_empower_jace",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
    statics=(
        StaticAbilitySpec(
            208155, STATIC_RULE["CONTROLLED_PLANESWALKERS_KEEP_ZERO_LOYALTY"]
        ),
        StaticAbilitySpec(
            208157,
            STATIC_RULE["CONTROLLED_PLANESWALKERS_GRANTED_LOYALTY"],
            granted_loyalty=GrantedLoyaltySpec(
                208156,
                2,
                "lurker_granted_loyalty",
                "This planeswalker deals 1 damage to each opponent and you gain 1 life.",
            ),
        ),
    ),
)
