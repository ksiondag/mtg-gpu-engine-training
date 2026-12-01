"""Resolution discard gates a typed enchantment search, reveal, hand and shuffle."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.programs import Label
from mtgai.rules.schema import CARD_KIND, CARD_TYPE, EVENT, OP, PREDICATE, ZONE

SPEC = CardSpec(
    definition=106509,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "pia_enchantment_search",
            (
                (OP["MAY_DISCARD"], 0, 0),
                (OP["BRANCH"], "search", "end"),
                Label("search"),
                (OP["SEARCH_BASIC_LAND"], CARD_TYPE["ENCHANTMENT"], 0),
                Label("end"),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            208400,
            EVENT["ZONE_CHANGED"],
            "pia_enchantment_search",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
)
