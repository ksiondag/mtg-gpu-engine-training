"""Convoke payment and each own noncreature cast's resolution-time team boost."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, KEYWORD, OP, RELATION

SPEC = CardSpec(
    definition=106501,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["CONVOKE"],
    triggers=(
        TriggerSpec(
            208389,
            EVENT["SPELL_CAST"],
            "winter_team_boost",
            creature=0,
            relation=RELATION["CONTROLLER"],
        ),
    ),
    programs=(
        EffectProgram(
            "winter_team_boost",
            ((OP["MODIFY_CONTROLLER_CREATURES"], 1, 0), (OP["END"], 0, 0)),
        ),
    ),
)
