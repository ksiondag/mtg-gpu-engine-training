"""Tethermage composes a resolution sacrifice, tapped entry and selected costs."""

from mtgai.rules.ability_specs import SelectedTapCostSpec, TriggerSpec
from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.programs import Label
from mtgai.rules.schema import CARD_KIND, CARD_TYPE, EVENT, OP, PREDICATE, ZONE, F

SPEC = CardSpec(
    definition=106395,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    triggers=(
        TriggerSpec(
            208266,
            EVENT["ZONE_CHANGED"],
            "tenured_land_heartwoods",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
    activations=(
        ActivationSpec(
            208267,
            ZONE["battlefield"],
            "",
            "tenured_two_counters",
            selected_tap=SelectedTapCostSpec(CARD_TYPE["ARTIFACT"], 2),
        ),
    ),
    programs=(
        EffectProgram(
            "tenured_land_heartwoods",
            (
                (OP["MAY_SACRIFICE_CONTROLLED_TYPE"], CARD_TYPE["LAND"], 0),
                (OP["BRANCH"], "paid", "done"),
                Label("paid"),
                (OP["CREATE_TAPPED_TOKENS"], 106561, 2),
                Label("done"),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "tenured_two_counters",
            ((OP["ADD_COUNTER"], F["counters"], 2), (OP["END"], 0, 0)),
        ),
    ),
)
