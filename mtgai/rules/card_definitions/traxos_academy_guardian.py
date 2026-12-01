"""Intrinsic cast-history reduction composes flying, vigilance and prowess."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram, NoncreatureCastReductionSpec
from mtgai.rules.schema import CARD_KIND, EVENT, KEYWORD, OP, RELATION

SPEC = CardSpec(
    definition=106467,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["FLYING"] | KEYWORD["VIGILANCE"],
    noncreature_cast_reduction=NoncreatureCastReductionSpec(208342, 2),
    triggers=(
        TriggerSpec(
            137,
            EVENT["SPELL_CAST"],
            "traxos_prowess",
            creature=0,
            relation=RELATION["CONTROLLER"],
        ),
    ),
    programs=(
        EffectProgram(
            "traxos_prowess", ((OP["MODIFY_SOURCE"], 1, 1), (OP["END"], 0, 0))
        ),
    ),
)
