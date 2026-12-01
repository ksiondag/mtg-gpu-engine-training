"""Edgar composes controlled other deaths and an independently other sacrifice cost."""

from mtgai.rules.ability_specs import (
    EventDeathTypesSpec,
    SelectedSacrificeCostSpec,
    TriggerSpec,
)
from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import (
    CARD_KIND,
    CARD_TYPE,
    EVENT,
    KEYWORD,
    OP,
    PREDICATE,
    RELATION,
    ZONE,
    F,
)

SPEC = CardSpec(
    definition=106515,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    triggers=(
        TriggerSpec(
            208409,
            EVENT["ZONE_CHANGED"],
            "edgar_ancient_death_gain",
            from_zone=ZONE["battlefield"],
            to_zone=ZONE["graveyard"],
            relation=RELATION["CONTROLLER"],
            predicate=PREDICATE["OTHER_SUBJECT"],
            death_types=EventDeathTypesSpec(
                CARD_TYPE["CREATURE"] | CARD_TYPE["PLANESWALKER"]
            ),
        ),
    ),
    activations=(
        ActivationSpec(
            ability=208410,
            source_zone=ZONE["battlefield"],
            cost="{2}",
            selected_sacrifice=SelectedSacrificeCostSpec(
                CARD_TYPE["CREATURE"] | CARD_TYPE["PLANESWALKER"], other=True
            ),
            program="edgar_ancient_counter_menace",
        ),
    ),
    programs=(
        EffectProgram(
            "edgar_ancient_death_gain",
            ((OP["GAIN_CONTROLLER"], 1, 0), (OP["END"], 0, 0)),
        ),
        EffectProgram(
            "edgar_ancient_counter_menace",
            (
                (OP["ADD_COUNTER"], F["counters"], 1),
                (OP["GRANT_SOURCE_KEYWORDS"], KEYWORD["MENACE"], 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
