"""Kwia composes creature keywords, ward and limited token creation."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, KEYWORD, OP, PREDICATE, RELATION

SPEC = CardSpec(
    definition=106378,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["FLYING"] | KEYWORD["VIGILANCE"] | KEYWORD["LIFELINK"],
    programs=(
        EffectProgram(
            "kwia_lotus", ((OP["CREATE_TOKENS"], 106562, 1), (OP["END"], 0, 0))
        ),
        EffectProgram(
            "ward_two", ((OP["COUNTER_UNLESS_PAY_GENERIC"], 2, 1), (OP["END"], 0, 0))
        ),
    ),
    triggers=(
        TriggerSpec(
            208245,
            EVENT["LIFE_GAINED"],
            "kwia_lotus",
            relation=RELATION["CONTROLLER"],
            per_turn_limit=1,
        ),
        TriggerSpec(
            141939,
            EVENT["BECOMES_TARGET"],
            "ward_two",
            relation=RELATION["OPPONENT"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
)
