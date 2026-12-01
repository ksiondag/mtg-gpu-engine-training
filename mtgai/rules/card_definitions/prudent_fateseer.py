"""Fateseer composes preparation and one shared scry/surveil trigger quota."""

from mtgai.rules.ability_specs import TriggerSpec, any_event
from mtgai.rules.card_specs import CardSpec, EffectProgram, PreparationSpec
from mtgai.rules.schema import CARD_KIND, EVENT, OP, RELATION

SPEC = CardSpec(
    definition=106385,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    preparation=PreparationSpec(face=106386, enters_ability=204300),
    triggers=(
        TriggerSpec(
            208254,
            any_event(EVENT["SCRIED"], EVENT["SURVEILLED"]),
            "fateseer_team",
            relation=RELATION["CONTROLLER"],
            per_turn_limit=1,
        ),
    ),
    programs=(
        EffectProgram(
            "fateseer_team",
            (
                (OP["MODIFY_CONTROLLER_CREATURES"], 1, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
