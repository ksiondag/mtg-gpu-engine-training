"""Prepare-cast copying and current controlled-creature preparation compose services."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, OP, PREDICATE, RELATION, ZONE

SPEC = CardSpec(
    definition=106413,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "codie_copy_prepare", ((OP["COPY_EVENT_SPELL"], 0, 0), (OP["END"], 0, 0))
        ),
        EffectProgram(
            "codie_prepare_team",
            ((OP["PREPARE_CONTROLLER_CREATURES"], 0, 0), (OP["END"], 0, 0)),
        ),
    ),
    triggers=(
        TriggerSpec(
            208285,
            EVENT["SPELL_CAST"],
            "codie_copy_prepare",
            relation=RELATION["CONTROLLER"],
            predicate=PREDICATE["PREPARE_SPELL_CAST"],
        ),
    ),
    activations=(
        ActivationSpec(
            208286,
            ZONE["battlefield"],
            "{W}{U}{B}{R}{G}",
            "codie_prepare_team",
            tap=True,
        ),
    ),
)
