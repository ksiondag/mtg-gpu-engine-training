"""Samut composes ordinary casting with a live controller-creature grant."""

from mtgai.rules.ability_specs import StaticAbilitySpec
from mtgai.rules.card_specs import CardSpec
from mtgai.rules.schema import CARD_KIND, KEYWORD, STATIC_RULE

SPEC = CardSpec(
    definition=106496,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    statics=(
        StaticAbilitySpec(
            ability=1567,
            rule=STATIC_RULE["CONTROLLER_CREATURE_KEYWORDS"],
            keywords=KEYWORD["HASTE"],
        ),
    ),
)
