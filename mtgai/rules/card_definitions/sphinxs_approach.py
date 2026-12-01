"""Complete Approach: ordinary draws, lawful resolution cost and qualified entry."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.card_text import name_key
from mtgai.rules.programs import Label
from mtgai.rules.schema import CARD_KIND, OP, ZONE
from mtgai.rules.subtypes import creature_type_id

SPEC = CardSpec(
    definition=106268,
    kind=CARD_KIND["INSTANT"],
    program="sphinxs_approach",
    programs=(
        EffectProgram(
            "sphinxs_approach",
            (
                (OP["DRAW_CONTROLLER"], 0, 0),
                (OP["DRAW_CONTROLLER"], 0, 0),
                (
                    OP["MAY_EXILE_SELF_AND_NAMED_GRAVEYARD"],
                    name_key("Sphinx's Approach"),
                    4,
                ),
                (OP["BRANCH"], "search", "done"),
                Label("search"),
                (
                    OP["SEARCH_BASIC_LAND"],
                    -creature_type_id("Sphinx"),
                    ZONE["battlefield"],
                ),
                Label("done"),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
