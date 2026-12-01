"""Full Ruric Thar composes inherent prevention and lifetime keywords."""

from mtgai.rules.ability_specs import StaticAbilitySpec
from mtgai.rules.card_specs import CardSpec
from mtgai.rules.schema import CARD_KIND, KEYWORD, STATIC_RULE

SPEC = CardSpec(
    definition=106510,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    inherent_uncounterable=138085,
    keywords=KEYWORD["REACH"] | KEYWORD["VIGILANCE"] | KEYWORD["TRAMPLE"],
    statics=(
        StaticAbilitySpec(
            ability=208401,
            rule=STATIC_RULE["SELF_NO_LIFETIME_COMBAT_DAMAGE_KEYWORDS"],
            keywords=KEYWORD["HEXPROOF"],
        ),
    ),
)
