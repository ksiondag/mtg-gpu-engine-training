"""Tetsuko composes permanent casting and a continuous blocking restriction."""

from mtgai.rules.ability_specs import StaticAbilitySpec
from mtgai.rules.card_specs import CardSpec
from mtgai.rules.schema import CARD_KIND, RELATION, STATIC_RULE

SPEC = CardSpec(
    definition=106466,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    statics=(
        StaticAbilitySpec(
            ability=118969,
            rule=STATIC_RULE["CONTROLLER_CREATURE_PT_MAX_CANT_BE_BLOCKED"],
            relation=RELATION["CONTROLLER"],
            creature=1,
            unblockable_pt_maximum=1,
        ),
    ),
)
