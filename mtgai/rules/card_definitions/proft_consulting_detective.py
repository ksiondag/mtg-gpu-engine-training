"""Proft composes a completed look trigger with optional payment, growth and draw."""

from mtgai.rules.ability_specs import TriggerSpec, any_event
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.programs import Label
from mtgai.rules.schema import CARD_KIND, EVENT, OP, RELATION, F

SPEC = CardSpec(
    definition=106463,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    triggers=(
        TriggerSpec(
            208340,
            any_event(EVENT["SCRIED"], EVENT["SURVEILLED"]),
            "proft_pay_grow_draw",
            relation=RELATION["CONTROLLER"],
        ),
    ),
    programs=(
        EffectProgram(
            "proft_pay_grow_draw",
            (
                (OP["MAY_PAY_GENERIC"], 2, 0),
                (OP["BRANCH"], "paid", "done"),
                Label("paid"),
                (OP["ADD_COUNTER"], F["counters"], 1),
                (OP["DRAW_CONTROLLER"], 0, 0),
                Label("done"),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
