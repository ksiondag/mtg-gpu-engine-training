"""Full white Ghalta, composed from cost and combat rule services."""

from mtgai.rules.ability_specs import StaticAbilitySpec
from mtgai.rules.card_specs import CardSpec, ConditionalGenericReductionSpec
from mtgai.rules.schema import CARD_KIND, SPELL_COST_CONDITION, STATIC_RULE

SPEC = CardSpec(
    definition=106442,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    conditional_generic_reduction=ConditionalGenericReductionSpec(
        ability=208305,
        amount=1,
        condition=SPELL_COST_CONDITION["GREATEST_CONTROLLED_CREATURE_TOUGHNESS"],
    ),
    statics=(
        StaticAbilitySpec(
            ability=121911, rule=STATIC_RULE["CONTROLLER_ATTACK_WITH_DEFENDER"]
        ),
        StaticAbilitySpec(
            ability=146818,
            rule=STATIC_RULE["CONTROLLER_TOUGHNESS_COMBAT_DAMAGE_IF_GREATER"],
        ),
    ),
)
