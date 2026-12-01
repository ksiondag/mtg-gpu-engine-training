"""Cultivator reuses prepared entry and combat-player graveyard land targeting."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram, PreparationSpec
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
    definition=106333,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["DEATHTOUCH"],
    preparation=PreparationSpec(106334, 204300),
    triggers=(
        TriggerSpec(
            208190,
            EVENT["COMBAT_DAMAGE_PLAYER"],
            "cultivator_return_land",
            predicate=PREDICATE["SOURCE_SUBJECT"],
            target_filter=TARGET_FILTER["OWN_GRAVEYARD_LAND_CARD"],
        ),
    ),
    programs=(
        EffectProgram(
            "cultivator_return_land",
            (
                (OP["MOVE_TARGET"], ZONE["graveyard"], ZONE["hand"]),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
