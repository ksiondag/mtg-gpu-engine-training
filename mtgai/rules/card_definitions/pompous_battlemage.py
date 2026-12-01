"""Prepared entry and prowess compose shared lifetime-bound rule operations."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram, PreparationSpec
from mtgai.rules.schema import CARD_KIND, EVENT, OP, RELATION

SPEC = CardSpec(
    definition=106321,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    preparation=PreparationSpec(face=106322, enters_ability=204300),
    triggers=(
        TriggerSpec(
            137,
            EVENT["SPELL_CAST"],
            "prowess_grow",
            creature=0,
            relation=RELATION["CONTROLLER"],
        ),
    ),
    programs=(
        EffectProgram("prowess_grow", ((OP["MODIFY_SOURCE"], 1, 1), (OP["END"], 0, 0))),
    ),
)
