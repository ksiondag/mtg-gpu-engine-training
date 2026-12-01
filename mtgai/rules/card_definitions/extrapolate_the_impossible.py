"""Full Extrapolate; provider-independent reveal and opponent selection."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.programs import Label
from mtgai.rules.schema import CARD_KIND, OP

SPEC = CardSpec(
    definition=106284,
    kind=CARD_KIND["SORCERY"],
    program="extrapolate_the_impossible",
    programs=(
        EffectProgram(
            "extrapolate_the_impossible",
            (
                (OP["MAY_REVEAL_OUTSIDE_DISTINCT_PAIR"], 0, 0),
                (OP["BRANCH"], "reveal", "done"),
                Label("reveal"),
                (OP["REVEAL_OUTSIDE_DISTINCT_PAIR"], 0, 0),
                (OP["OPPONENT_CHOOSE_REVEALED_TO_HAND"], 0, 0),
                Label("done"),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
