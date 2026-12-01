"""Haste and a temporary mana-cost flashback grant to an owned graveyard spell."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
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
    definition=106326,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["HASTE"],
    triggers=(
        TriggerSpec(
            99423,
            EVENT["ZONE_CHANGED"],
            "stingcaster_flashback",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
            target_filter=TARGET_FILTER["OWN_GRAVEYARD_INSTANT_OR_SORCERY_CARD"],
        ),
    ),
    programs=(
        EffectProgram(
            "stingcaster_flashback",
            ((OP["GRANT_TARGET_MANA_COST_FLASHBACK"], 0, 0), (OP["END"], 0, 0)),
        ),
    ),
)
