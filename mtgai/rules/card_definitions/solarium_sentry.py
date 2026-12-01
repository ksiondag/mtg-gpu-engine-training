"""Solarium Sentry composes an occurrence subject filter and controller life gain."""

from mtgai.rules.ability_specs import EventSubjectManaValueMaxSpec, TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, OP, RELATION

SPEC = CardSpec(
    definition=106388,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "solarium_gain_two", ((OP["GAIN_CONTROLLER"], 2, 0), (OP["END"], 0, 0))
        ),
    ),
    triggers=(
        TriggerSpec(
            208257,
            EVENT["SPELL_CAST"],
            "solarium_gain_two",
            relation=RELATION["OPPONENT"],
            subject_mana_value_max=EventSubjectManaValueMaxSpec(2),
        ),
    ),
)
