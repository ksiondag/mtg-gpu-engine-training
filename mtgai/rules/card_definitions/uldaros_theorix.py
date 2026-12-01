"""Cast-qualified nonland type targets, card copies and a shared free-cast budget."""

from mtgai.rules.ability_specs import CardTypeTargetSetSpec, TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import (
    CARD_KIND,
    CONDITION,
    EVENT,
    KEYWORD,
    OP,
    PREDICATE,
    TARGET_SET_TYPES,
    ZONE,
)

SPEC = CardSpec(
    definition=106401,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["FLYING"],
    triggers=(
        TriggerSpec(
            ability=208274,
            event=EVENT["ZONE_CHANGED"],
            program="uldaros_copy_cast",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
            condition=CONDITION["SOURCE_CAST_BY_CONTROLLER"],
            target_set=CardTypeTargetSetSpec(sum(TARGET_SET_TYPES)),
        ),
    ),
    programs=(
        EffectProgram(
            "uldaros_copy_cast",
            (
                (OP["EXILE_COPY_TARGET_SET"], 0, 0),
                (OP["CAST_CARD_COPIES_BUDGET"], 6, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
