"""Full flying Dragon and pre-creation artifact-token replacement."""

from mtgai.rules.ability_specs import StaticAbilitySpec, TokenCreationReplacementSpec
from mtgai.rules.card_specs import CardSpec
from mtgai.rules.schema import CARD_KIND, CARD_TYPE, KEYWORD, STATIC_RULE

SPEC = CardSpec(
    definition=106310,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["FLYING"],
    statics=(
        StaticAbilitySpec(
            208172,
            STATIC_RULE["CONTROLLER_TOKEN_CREATION_REPLACEMENT"],
            token_creation_replacement=TokenCreationReplacementSpec(
                CARD_TYPE["ARTIFACT"], 106557
            ),
        ),
    ),
)
