"""Prepared 3/3 front reuses ordinary prowess and preparation."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, PreparationSpec
from mtgai.rules.schema import CARD_KIND, EVENT, RELATION

SPEC = CardSpec(
    definition=106323,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    preparation=PreparationSpec(face=106324, enters_ability=204300),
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
