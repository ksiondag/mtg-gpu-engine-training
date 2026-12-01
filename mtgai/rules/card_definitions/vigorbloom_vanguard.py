"""Vanguard composes preparation with a live counter-qualified keyword grant."""

from mtgai.rules.ability_specs import RecipientCounterSpec, StaticAbilitySpec
from mtgai.rules.card_specs import CardSpec, PreparationSpec
from mtgai.rules.schema import CARD_KIND, KEYWORD, STATIC_RULE, F

SPEC = CardSpec(
    definition=106403,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    preparation=PreparationSpec(face=106404, enters_ability=204300),
    statics=(
        StaticAbilitySpec(
            ability=208278,
            rule=STATIC_RULE["CONTROLLER_CREATURE_KEYWORDS"],
            keywords=KEYWORD["VIGILANCE"],
            recipient_counter=RecipientCounterSpec(F["counters"]),
        ),
    ),
)
