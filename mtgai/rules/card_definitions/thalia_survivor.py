"""Thalia composes ordinary creature entry, lifelink and an opposing spell tax."""

from mtgai.rules.ability_specs import StaticAbilitySpec
from mtgai.rules.card_specs import CardSpec
from mtgai.rules.schema import CARD_KIND, KEYWORD, RELATION, STATIC_RULE

SPEC = CardSpec(
    definition=106450,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["LIFELINK"],
    statics=(
        StaticAbilitySpec(
            ability=208316,
            rule=STATIC_RULE["GENERIC_SPELL_COST"],
            generic_cost=1,
            relation=RELATION["OPPONENT"],
            creature=0,
        ),
    ),
)
