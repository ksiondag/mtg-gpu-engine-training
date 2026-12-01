"""Full optional basic-land entry and dies draw, using common rule services."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.programs import Label
from mtgai.rules.schema import CARD_KIND, EVENT, OP, PREDICATE, ZONE

SPEC = CardSpec(
    definition=106348,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "simulacrum_search",
            (
                (OP["MAY"], 0, 0),
                (OP["BRANCH"], "search", "done"),
                Label("search"),
                (OP["SEARCH_BASIC_LAND"], 0, ZONE["battlefield"]),
                Label("done"),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            92125,
            EVENT["ZONE_CHANGED"],
            "simulacrum_search",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
        TriggerSpec(
            17519,
            EVENT["ZONE_CHANGED"],
            "draw_one_controller",
            from_zone=ZONE["battlefield"],
            to_zone=ZONE["graveyard"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
)
