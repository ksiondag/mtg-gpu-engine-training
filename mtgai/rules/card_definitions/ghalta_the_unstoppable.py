"""Green Ghalta, using current power and source-excluding trample."""

from mtgai.rules.ability_specs import StaticAbilitySpec
from mtgai.rules.card_specs import CardSpec, ConditionalGenericReductionSpec
from mtgai.rules.schema import CARD_KIND, KEYWORD, SPELL_COST_CONDITION, STATIC_RULE

SPEC = CardSpec(
    definition=106505,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["TRAMPLE"],
    conditional_generic_reduction=ConditionalGenericReductionSpec(
        ability=136090,
        amount=1,
        condition=SPELL_COST_CONDITION["GREATEST_CONTROLLED_CREATURE_POWER"],
    ),
    statics=(
        StaticAbilitySpec(
            ability=20623,
            rule=STATIC_RULE["CONTROLLER_CREATURE_KEYWORDS"],
            keywords=KEYWORD["TRAMPLE"],
            recipient_excludes_source=True,
        ),
    ),
)
