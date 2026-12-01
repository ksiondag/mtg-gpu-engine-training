"""Gideon is a creature composing Ward and opponent-event damage."""

from mtgai.rules.ability_specs import EventEntryTypesSpec, TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import (
    CARD_KIND,
    CARD_TYPE,
    EVENT,
    OP,
    PREDICATE,
    RELATION,
    ZONE,
)

SPEC = CardSpec(
    definition=106475,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "ward_discard",
            ((OP["COUNTER_UNLESS_PAY_DISCARD"], 0, 0), (OP["END"], 0, 0)),
        ),
        EffectProgram(
            "gideon_opponent_damage", ((OP["DAMAGE_OPPONENT"], 1, 0), (OP["END"], 0, 0))
        ),
    ),
    triggers=(
        TriggerSpec(
            143752,
            EVENT["BECOMES_TARGET"],
            "ward_discard",
            relation=RELATION["OPPONENT"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
        TriggerSpec(
            208354,
            EVENT["ZONE_CHANGED"],
            "gideon_opponent_damage",
            to_zone=ZONE["battlefield"],
            relation=RELATION["OPPONENT"],
            entry_types=EventEntryTypesSpec(CARD_TYPE["CREATURE"]),
        ),
        TriggerSpec(
            208355,
            EVENT["LOYALTY_ACTIVATED"],
            "gideon_opponent_damage",
            relation=RELATION["OPPONENT"],
        ),
    ),
)
