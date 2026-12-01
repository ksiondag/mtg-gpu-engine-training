"""Blessed Ghoul composes hybrid cost, lifelink and source-return services."""

from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, KEYWORD, OP, ZONE

SPEC = CardSpec(
    definition=106358,
    kind=CARD_KIND["CREATURE"],
    program="creature_spell",
    keywords=KEYWORD["LIFELINK"],
    programs=(
        EffectProgram(
            "blessed_ghoul_return",
            (
                (OP["MOVE_SOURCE"], ZONE["graveyard"], ZONE["hand"]),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    activations=(
        ActivationSpec(208221, ZONE["graveyard"], "{2}{W/B}", "blessed_ghoul_return"),
    ),
)
