"""Global tapped-entry replacement through the live static-rule registry."""

from mtgai.rules.ability_specs import StaticAbilitySpec
from mtgai.rules.card_specs import CardSpec
from mtgai.rules.schema import CARD_KIND, CARD_TYPE, STATIC_RULE

SPEC = CardSpec(
    definition=106575,
    kind=CARD_KIND["ENCHANTMENT"],
    program="permanent_spell",
    statics=(
        StaticAbilitySpec(
            ability=6866,
            rule=STATIC_RULE["TYPES_ENTER_TAPPED"],
            entry_types=CARD_TYPE["ARTIFACT"] | CARD_TYPE["LAND"],
        ),
    ),
)
