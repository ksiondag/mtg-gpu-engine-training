"""Full Pyromancer grants an ordinary positive-cost loyalty stack ability."""

from mtgai.rules.ability_specs import GrantedLoyaltySpec, StaticAbilitySpec, TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.mana_cost import SYMBOLS
from mtgai.rules.schema import CARD_KIND, EVENT, OP, PREDICATE, STATIC_RULE, ZONE

SPEC = CardSpec(
    definition=106499,
    kind=CARD_KIND["ENCHANTMENT"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "pyromancer_red_mana",
            ((OP["ADD_MANA"], SYMBOLS["R"], 1), (OP["END"], 0, 0)),
        ),
    ),
    triggers=(
        TriggerSpec(
            208187,
            EVENT["ZONE_CHANGED"],
            "empower_jace_two",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
    statics=(
        StaticAbilitySpec(
            208386,
            STATIC_RULE["CONTROLLED_PLANESWALKERS_GRANTED_LOYALTY"],
            granted_loyalty=GrantedLoyaltySpec(
                208385, 1, "pyromancer_red_mana", "Add {R}."
            ),
        ),
    ),
)
