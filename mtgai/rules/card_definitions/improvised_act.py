"""Optional discard is a rule operation; conditional drawing is composition."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.programs import Label
from mtgai.rules.schema import CARD_KIND, OP

SPEC = CardSpec(
    definition=106322,
    kind=CARD_KIND["SORCERY"],
    program="improvised_act",
    prepared_only=True,
    programs=(
        EffectProgram(
            "improvised_act",
            (
                (OP["MAY_DISCARD"], 0, 0),
                (OP["BRANCH"], "draw", "end"),
                Label("draw"),
                (OP["DRAW_CONTROLLER"], 0, 0),
                Label("end"),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
