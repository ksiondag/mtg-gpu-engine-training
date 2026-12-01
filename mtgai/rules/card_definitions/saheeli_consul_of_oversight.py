"""One shared scry/surveil quota creates the existing flying Thopter."""

from mtgai.rules.ability_specs import TriggerSpec, any_event
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, KEYWORD, OP, RELATION

SPEC = CardSpec(
    definition=106448,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["FLYING"],
    triggers=(
        TriggerSpec(
            208314,
            any_event(EVENT["SCRIED"], EVENT["SURVEILLED"]),
            "saheeli_consul_thopter",
            relation=RELATION["CONTROLLER"],
            per_turn_limit=1,
        ),
    ),
    programs=(
        EffectProgram(
            "saheeli_consul_thopter",
            ((OP["CREATE_TOKENS"], 106564, 1), (OP["END"], 0, 0)),
        ),
    ),
)
