"""Actual optional resolution discard creates a distinct targeted reflexive trigger."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.programs import Label, ProgramRef
from mtgai.rules.schema import (
    CARD_KIND,
    EVENT,
    KEYWORD,
    OP,
    PREDICATE,
    TARGET_FILTER,
    ZONE,
)

SPEC = CardSpec(
    definition=106327,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["REACH"],
    programs=(
        EffectProgram(
            "technician_discard",
            (
                (OP["MAY_DISCARD"], 0, 0),
                (OP["BRANCH"], "damage", "end"),
                Label("damage"),
                (OP["QUEUE_REFLEXIVE"], ProgramRef("technician_damage"), 0),
                Label("end"),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "technician_damage",
            (
                (OP["REFLEXIVE_ENTRY"], 208429, TARGET_FILTER["ANY_TARGET"]),
                (OP["DAMAGE_TARGET"], 2, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            208184,
            EVENT["ZONE_CHANGED"],
            "technician_discard",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
)
