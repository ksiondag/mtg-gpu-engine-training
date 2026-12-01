"""Creature Kiora: ordinary self-entry and eight-mana Dragon ability."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, OP, PREDICATE, RELATION, ZONE

SPEC = CardSpec(
    definition=106492,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "kiora_fire_dragon", ((OP["CREATE_TOKENS"], 106557, 1), (OP["END"], 0, 0))
        ),
    ),
    triggers=(
        TriggerSpec(
            202750,
            EVENT["ZONE_CHANGED"],
            "kiora_fire_dragon",
            relation=RELATION["CONTROLLER"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
            to_zone=ZONE["battlefield"],
        ),
    ),
    activations=(
        ActivationSpec(208379, ZONE["battlefield"], "{8}", "kiora_fire_dragon"),
    ),
)
