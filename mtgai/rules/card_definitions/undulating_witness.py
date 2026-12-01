"""Flying, lifetime-bound self-pump and basic landcycling compose shared services."""

from mtgai.rules.card_specs import (
    ActivationSpec,
    BasicLandcyclingSpec,
    CardSpec,
    EffectProgram,
)
from mtgai.rules.schema import CARD_KIND, KEYWORD, OP, ZONE

SPEC = CardSpec(
    definition=106272,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["FLYING"],
    programs=(
        EffectProgram(
            "witness_pump", ((OP["MODIFY_SOURCE"], 1, -1), (OP["END"], 0, 0))
        ),
    ),
    activations=(ActivationSpec(153236, ZONE["battlefield"], "{2}", "witness_pump"),),
    basic_landcycling=(BasicLandcyclingSpec(170331, "{2}"),),
)
