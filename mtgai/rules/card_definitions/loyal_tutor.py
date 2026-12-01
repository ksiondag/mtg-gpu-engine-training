"""Printed planeswalker-card search, reveal, shuffle, then selected card on top."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, CARD_TYPE, OP, ZONE

SPEC = CardSpec(
    definition=106239,
    kind=CARD_KIND["INSTANT"],
    program="loyal_tutor_search",
    programs=(
        EffectProgram(
            "loyal_tutor_search",
            (
                (OP["SEARCH_BASIC_LAND"], CARD_TYPE["PLANESWALKER"], ZONE["library"]),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
