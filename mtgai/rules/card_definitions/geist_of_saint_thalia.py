"""Geist reuses the shared caster-relative generic spell cost modifier."""

from mtgai.rules.ability_specs import StaticAbilitySpec
from mtgai.rules.card_specs import CardSpec
from mtgai.rules.schema import CARD_KIND, KEYWORD, RELATION, STATIC_RULE

SPEC = CardSpec(
    definition=106459,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["FLYING"],
    statics=(
        StaticAbilitySpec(
            ability=173996,
            rule=STATIC_RULE["GENERIC_SPELL_COST"],
            generic_cost=-1,
            relation=RELATION["CONTROLLER"],
            creature=0,
        ),
    ),
)
