"""Terminal Criticism composes current destruction followed by controller life."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import (
    CARD_COLOR,
    CARD_KIND,
    OP,
    TARGET_FILTER,
    TARGET_INFORMATION,
)
from mtgai.rules.target_filters import with_required_colors

SPEC = CardSpec(
    definition=106297,
    kind=CARD_KIND["INSTANT"],
    program="terminal_criticism",
    target_filter=with_required_colors(
        TARGET_FILTER["CREATURE_OR_PLANESWALKER"],
        CARD_COLOR["BLUE"] | CARD_COLOR["RED"],
    ),
    programs=(
        EffectProgram(
            "terminal_criticism",
            (
                (OP["DESTROY_TARGET"], TARGET_INFORMATION["CURRENT"], 0),
                (OP["GAIN_CONTROLLER"], 1, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
