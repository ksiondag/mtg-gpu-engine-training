"""Denzilore composes flash/flying and one unlimited scry/surveil counter group."""

from mtgai.rules.ability_specs import TriggerSpec, any_event
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, KEYWORD, OP, RELATION, F

SPEC = CardSpec(
    definition=106363,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["FLYING"],
    flash=True,
    triggers=(
        TriggerSpec(
            ability=208230,
            event=any_event(EVENT["SCRIED"], EVENT["SURVEILLED"]),
            program="denzilore_team_counters",
            relation=RELATION["CONTROLLER"],
        ),
    ),
    programs=(
        EffectProgram(
            "denzilore_team_counters",
            (
                (OP["ADD_CONTROLLER_CREATURE_COUNTERS"], F["counters"], 1),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
