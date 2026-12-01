"""Optional resolving sacrifice gates typed search, ordinary entry and shuffle."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.programs import Label
from mtgai.rules.schema import CARD_KIND, CARD_TYPE, OP, ZONE

SPEC = CardSpec(
    definition=106367,
    kind=CARD_KIND["SORCERY"],
    program="sacrifice_planeswalker_search_battlefield",
    programs=(
        EffectProgram(
            "sacrifice_planeswalker_search_battlefield",
            (
                (OP["MAY_SACRIFICE_CONTROLLED_TYPE"], CARD_TYPE["PLANESWALKER"], 0),
                (OP["BRANCH"], "search", "done"),
                Label("search"),
                (
                    OP["SEARCH_BASIC_LAND"],
                    CARD_TYPE["PLANESWALKER"],
                    ZONE["battlefield"],
                ),
                Label("done"),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
