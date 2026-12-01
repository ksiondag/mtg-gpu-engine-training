"""Protege's Awakening is a simple ordered composition of existing services."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, OP

SPEC = CardSpec(
    definition=106263,
    kind=CARD_KIND["SORCERY"],
    program="awakening_empower_draw",
    programs=(
        EffectProgram(
            "awakening_empower_draw",
            (
                (OP["EMPOWER"], 106555, 6),
                (OP["DRAW_CONTROLLER"], 0, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
