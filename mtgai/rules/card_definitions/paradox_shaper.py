"""Paradox composes upkeep preparation and an unrestricted graveyard bottom activation."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import (
    ActivationSpec,
    CardSpec,
    EffectProgram,
    PreparationSpec,
)
from mtgai.rules.schema import (
    CARD_KIND,
    CONDITION,
    EVENT,
    OP,
    RELATION,
    STEP,
    TARGET_FILTER,
    ZONE,
)

SPEC = CardSpec(
    definition=106381,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    preparation=PreparationSpec(face=106382),
    triggers=(
        TriggerSpec(
            208250,
            EVENT["PHASE_BEGAN"],
            "upkeep_prepare_source",
            turn_step=STEP["UPKEEP"],
            relation=RELATION["CONTROLLER"],
            condition=CONDITION["SOURCE_NOT_PREPARED"],
        ),
    ),
    activations=(
        ActivationSpec(
            ability=63542,
            source_zone=ZONE["battlefield"],
            cost="{2}",
            program="graveyard_card_bottom",
            target_filter=TARGET_FILTER["OWN_GRAVEYARD_CARD"],
        ),
    ),
    programs=(
        EffectProgram(
            "graveyard_card_bottom",
            (
                (OP["MOVE_TARGET"], ZONE["graveyard"], ZONE["library"]),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
