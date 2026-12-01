"""Full Repentant: another controlled union entry mills; exhaust reanimates."""

from mtgai.rules.ability_specs import EventEntryTypesSpec, TriggerSpec
from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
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
    definition=106476,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    triggers=(
        TriggerSpec(
            208356,
            EVENT["ZONE_CHANGED"],
            "repentant_mill",
            to_zone=ZONE["battlefield"],
            relation=RELATION["CONTROLLER"],
            predicate=PREDICATE["OTHER_SUBJECT"],
            entry_types=EventEntryTypesSpec(
                CARD_TYPE["CREATURE"] | CARD_TYPE["PLANESWALKER"]
            ),
        ),
    ),
    activations=(
        ActivationSpec(
            208357,
            ZONE["battlefield"],
            "{5}{B}",
            "repentant_reanimate",
            target_filter=TARGET_FILTER["OWN_GRAVEYARD_CREATURE_OR_PLANESWALKER_CARD"],
            exhaust=True,
            sorcery_only=True,
        ),
    ),
    programs=(
        EffectProgram(
            "repentant_mill", ((OP["MILL_CONTROLLER"], 2, 0), (OP["END"], 0, 0))
        ),
        EffectProgram(
            "repentant_reanimate",
            (
                (OP["MOVE_TARGET"], ZONE["graveyard"], ZONE["battlefield"]),
                (OP["ADD_COUNTER"], F["counters"], 1),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
