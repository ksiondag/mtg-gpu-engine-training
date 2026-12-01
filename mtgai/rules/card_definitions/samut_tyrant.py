"""Full Samut composes ordinary creature casting and a live stack grant."""

from mtgai.rules.ability_specs import StaticAbilitySpec
from mtgai.rules.card_specs import CardSpec
from mtgai.rules.schema import CARD_KIND, RELATION, STATIC_RULE

SPEC = CardSpec(
    definition=106465,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    statics=(
        StaticAbilitySpec(
            ability=208341,
            rule=STATIC_RULE["CONTROLLER_INSTANT_SORCERY_SPLIT_SECOND"],
            relation=RELATION["CONTROLLER"],
        ),
    ),
)
