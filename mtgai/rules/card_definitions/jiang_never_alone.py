"""Jiang is a creature: exact Mowu creation and all controlled tokens untap."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, OP, PREDICATE, RELATION, STEP, ZONE

SPEC = CardSpec(
    definition=106506,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "jiang_create_mowu", ((OP["CREATE_TOKENS"], 106560, 1), (OP["END"], 0, 0))
        ),
        EffectProgram(
            "untap_controller_tokens",
            ((OP["UNTAP_CONTROLLER_TOKENS"], 0, 0), (OP["END"], 0, 0)),
        ),
    ),
    triggers=(
        TriggerSpec(
            208396,
            EVENT["ZONE_CHANGED"],
            "jiang_create_mowu",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
        TriggerSpec(
            208397,
            EVENT["PHASE_BEGAN"],
            "untap_controller_tokens",
            turn_step=STEP["END"],
            relation=RELATION["CONTROLLER"],
        ),
    ),
)
