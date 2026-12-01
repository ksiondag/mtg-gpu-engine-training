"""Chandra's Emberling composes haste and an unrestricted noncreature-cast trigger."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, KEYWORD, OP, RELATION, F

SPEC = CardSpec(
    definition=106306,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["HASTE"],
    triggers=(
        TriggerSpec(
            1208,
            EVENT["SPELL_CAST"],
            "emberling_grow",
            creature=0,
            relation=RELATION["CONTROLLER"],
        ),
    ),
    programs=(
        EffectProgram(
            "emberling_grow", ((OP["ADD_COUNTER"], F["counters"], 1), (OP["END"], 0, 0))
        ),
    ),
)
