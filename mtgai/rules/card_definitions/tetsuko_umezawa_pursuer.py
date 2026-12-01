"""Pursuer composes occurrence filtering, attributed damage, prowess and combat."""

from mtgai.rules.ability_specs import EventSubjectPowerOrToughnessMaxSpec, TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, KEYWORD, OP, RELATION

SPEC = CardSpec(
    definition=106497,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["DOUBLE_STRIKE"],
    programs=(
        EffectProgram(
            "pursuer_prowess", ((OP["MODIFY_SOURCE"], 1, 1), (OP["END"], 0, 0))
        ),
        EffectProgram(
            "pursuer_blocker_damage",
            ((OP["DAMAGE_EVENT_SUBJECT_CONTROLLER"], 1, 0), (OP["END"], 0, 0)),
        ),
    ),
    triggers=(
        TriggerSpec(
            137,
            EVENT["SPELL_CAST"],
            "pursuer_prowess",
            creature=0,
            relation=RELATION["CONTROLLER"],
        ),
        TriggerSpec(
            208383,
            EVENT["BLOCK_DECLARED"],
            "pursuer_blocker_damage",
            creature=1,
            relation=RELATION["OPPONENT"],
            subject_pt_max=EventSubjectPowerOrToughnessMaxSpec(1),
        ),
    ),
)
