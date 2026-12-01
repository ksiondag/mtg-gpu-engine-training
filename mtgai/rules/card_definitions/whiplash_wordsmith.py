"""Wordsmith composes prepared entry with a live opponent-damage condition."""

from mtgai.rules.ability_specs import StaticAbilitySpec
from mtgai.rules.card_specs import CardSpec, PreparationSpec
from mtgai.rules.schema import CARD_KIND, KEYWORD, STATIC_RULE

SPEC = CardSpec(
    definition=106407,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    preparation=PreparationSpec(face=106408, enters_ability=204300),
    statics=(
        StaticAbilitySpec(
            208281,
            rule=STATIC_RULE["SELF_OPPONENT_NONCOMBAT_DAMAGE_KEYWORDS"],
            keywords=KEYWORD["FLYING"] | KEYWORD["HASTE"],
        ),
    ),
)
