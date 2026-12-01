"""Primal composes full milling, a separate reflexive and tapped ordinary entry."""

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
    definition=106383,
    kind=CARD_KIND["CREATURE"],
    keywords=KEYWORD["MENACE"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "primal_mill",
            (
                (OP["MILL_CONTROLLER"], 4, 0),
                (OP["BRANCH"], "completed", "done"),
                Label("completed"),
                (OP["QUEUE_REFLEXIVE"], ProgramRef("primal_return"), 0),
                Label("done"),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "primal_return",
            (
                (
                    OP["REFLEXIVE_ENTRY"],
                    208430,
                    TARGET_FILTER["OWN_GRAVEYARD_LAND_CARD"],
                ),
                (OP["RETURN_TARGET_TAPPED"], 0, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            208251,
            EVENT["ZONE_CHANGED"],
            "primal_mill",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
)
