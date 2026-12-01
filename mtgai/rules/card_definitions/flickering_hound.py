"""An actual own creature cast blinks up to one other controlled creature."""

from mtgai.rules.ability_specs import EventCastTypesSpec, TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import (
    CARD_KIND,
    CARD_TYPE,
    EVENT,
    OP,
    RELATION,
    TARGET_FILTER,
    TARGET_FLAG,
)

SPEC = CardSpec(
    definition=106232,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    triggers=(
        TriggerSpec(
            208090,
            EVENT["SPELL_CAST"],
            "exile_and_return_target_card",
            relation=RELATION["CONTROLLER"],
            cast_types=EventCastTypesSpec(CARD_TYPE["CREATURE"]),
            target_filter=TARGET_FILTER["OTHER_CONTROLLED_CREATURE"]
            | TARGET_FLAG["OPTIONAL"],
        ),
    ),
    programs=(
        EffectProgram(
            "exile_and_return_target_card",
            (
                (OP["EXILE_TARGET_CARD_RECEIPT"], 0, 0),
                (OP["RETURN_MOVED_CARD"], 0, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
