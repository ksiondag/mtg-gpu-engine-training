"""Fulcrum composes ordered loot, typed self-exile and normal mass destruction."""

from mtgai.rules.ability_specs import SelfExileCostSpec, TriggerSpec
from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, CARD_TYPE, EVENT, OP, PREDICATE, ZONE

SPEC = CardSpec(
    definition=106414,
    kind=CARD_KIND["ARTIFACT"],
    program="permanent_spell",
    triggers=(
        TriggerSpec(
            92280,
            EVENT["ZONE_CHANGED"],
            "fulcrum_loot",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
    activations=(
        ActivationSpec(
            208287,
            ZONE["battlefield"],
            "{5}",
            "fulcrum_destroy_creatures",
            source_move_to=ZONE["exile"],
            tap=True,
            sorcery_only=True,
            self_exile=SelfExileCostSpec("The Echoverse Fulcrum"),
        ),
    ),
    programs=(
        EffectProgram(
            "fulcrum_loot",
            (
                (OP["DRAW_CONTROLLER"], 0, 0),
                (OP["DISCARD_CONTROLLER"], 0, 0),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "fulcrum_destroy_creatures",
            (
                (OP["DESTROY_MATCHING_PERMANENTS"], CARD_TYPE["CREATURE"], 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
