"""Cruel reads actual target-player movement history at resolution."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, OP, TARGET_FILTER

SPEC = CardSpec(
    definition=106251,
    kind=CARD_KIND["SORCERY"],
    program="cruel_calculations",
    target_filter=TARGET_FILTER["PLAYER"],
    programs=(
        EffectProgram(
            "cruel_calculations",
            (
                (OP["READ_TARGET_PLAYER_LIBRARY_GRAVEYARD_HISTORY"], 0, 0),
                (OP["DRAW_CONTROLLER_VALUE"], 0, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
