"""Prepared front composes flying, ordinary prowess and inset lifetime."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, PreparationSpec
from mtgai.rules.schema import CARD_KIND, EVENT, KEYWORD, RELATION

SPEC = CardSpec(
    definition=106274,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["FLYING"],
    preparation=PreparationSpec(face=106275, enters_ability=204300),
    triggers=(
        TriggerSpec(
            137,
            EVENT["SPELL_CAST"],
            "pursuer_prowess",
            creature=0,
            relation=RELATION["CONTROLLER"],
        ),
    ),
)
