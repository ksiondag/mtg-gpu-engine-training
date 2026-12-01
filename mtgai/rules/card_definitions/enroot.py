"""The full prepared Enroot face searches any land into graveyard, then shuffles."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, CARD_TYPE, OP, ZONE

SPEC = CardSpec(
    definition=106334,
    kind=CARD_KIND["SORCERY"],
    program="enroot_search",
    prepared_only=True,
    programs=(
        EffectProgram(
            "enroot_search",
            (
                (OP["SEARCH_BASIC_LAND"], CARD_TYPE["LAND"], ZONE["graveyard"]),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
