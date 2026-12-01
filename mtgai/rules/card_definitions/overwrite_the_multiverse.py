"""Overwrite composes a nontargeted simultaneous sweep and counted Empower."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, CARD_TYPE, OP, ZONE

SPEC = CardSpec(
    definition=106288,
    kind=CARD_KIND["SORCERY"],
    program="exile_creatures_empower_count",
    programs=(
        EffectProgram(
            "exile_creatures_empower_count",
            (
                (OP["MOVE_MATCHING_PERMANENTS"], CARD_TYPE["CREATURE"], ZONE["exile"]),
                (OP["EMPOWER_VALUE"], 106555, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
