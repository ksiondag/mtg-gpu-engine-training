"""Prepared Diviner grows for each controller scry or surveil, without a quota."""

from mtgai.rules.ability_specs import TriggerSpec, any_event
from mtgai.rules.card_specs import CardSpec, EffectProgram, PreparationSpec
from mtgai.rules.schema import CARD_KIND, EVENT, OP, RELATION

SPEC = CardSpec(
    definition=106253,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    preparation=PreparationSpec(face=106254, enters_ability=204300),
    triggers=(
        TriggerSpec(
            ability=208110,
            event=any_event(EVENT["SCRIED"], EVENT["SURVEILLED"]),
            program="diviner_look_grow",
            relation=RELATION["CONTROLLER"],
        ),
    ),
    programs=(
        EffectProgram(
            "diviner_look_grow", ((OP["MODIFY_SOURCE"], 1, 1), (OP["END"], 0, 0))
        ),
    ),
)
