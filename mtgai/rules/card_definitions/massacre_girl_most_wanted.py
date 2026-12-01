"""Full printed Massacre Girl: another controlled death drains; damage grows."""

from mtgai.rules.ability_specs import EventDeathTypesSpec, TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import (
    CARD_KIND,
    CARD_TYPE,
    EVENT,
    OP,
    PREDICATE,
    RELATION,
    TARGET_FILTER,
    ZONE,
    F,
)

SPEC = CardSpec(
    definition=106479,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    triggers=(
        TriggerSpec(
            208361,
            EVENT["ZONE_CHANGED"],
            "massacre_death_drain",
            from_zone=ZONE["battlefield"],
            to_zone=ZONE["graveyard"],
            relation=RELATION["CONTROLLER"],
            predicate=PREDICATE["OTHER_SUBJECT"],
            death_types=EventDeathTypesSpec(
                CARD_TYPE["CREATURE"] | CARD_TYPE["PLANESWALKER"]
            ),
            target_filter=TARGET_FILTER["OPPONENT_PLAYER"],
        ),
        TriggerSpec(
            208362,
            EVENT["NONCOMBAT_DAMAGE_PLAYER"],
            "massacre_damage_counter",
            predicate=PREDICATE["OPPONENT_NONCOMBAT_DAMAGE_GROUP"],
        ),
    ),
    programs=(
        EffectProgram(
            "massacre_death_drain",
            (
                (OP["DAMAGE_TARGET"], 1, 0),
                (OP["GAIN_CONTROLLER"], 1, 0),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "massacre_damage_counter",
            ((OP["ADD_COUNTER"], F["counters"], 1), (OP["END"], 0, 0)),
        ),
    ),
)
