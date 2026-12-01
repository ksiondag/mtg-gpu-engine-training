"""Your Fate Ends Here composes MV-filtered destruction and surveil."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, LOOK, OP, TARGET_FILTER, TARGET_INFORMATION
from mtgai.rules.target_filters import with_minimum_mana_value

SPEC = CardSpec(
    definition=106249,
    kind=CARD_KIND["INSTANT"],
    program="your_fate_ends_here",
    target_filter=with_minimum_mana_value(TARGET_FILTER["CREATURE_OR_PLANESWALKER"], 3),
    programs=(
        EffectProgram(
            "your_fate_ends_here",
            (
                (OP["DESTROY_TARGET"], TARGET_INFORMATION["CURRENT"], 0),
                (OP["LOOK_ONE"], LOOK["SURVEIL"], 1),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
