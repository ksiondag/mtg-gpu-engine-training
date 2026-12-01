"""Actual dealt-damage amount retained by the trigger; optional grouped lands."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.programs import Label
from mtgai.rules.schema import (
    CARD_KIND,
    EVENT,
    KEYWORD,
    LIBRARY_SEARCH,
    OP,
    PREDICATE,
    ZONE,
)

SPEC = CardSpec(
    definition=106341,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["VIGILANCE"],
    triggers=(
        TriggerSpec(
            208200,
            (
                EVENT["COMBAT_DAMAGE_CREATURE"],
                EVENT["COMBAT_DAMAGE_PLANESWALKER"],
                EVENT["NONCOMBAT_DAMAGE_PERMANENT"],
            ),
            "damage_optional_land_search",
            predicate=PREDICATE["SOURCE_RECEIVES_DAMAGE_GROUP"],
        ),
    ),
    programs=(
        EffectProgram(
            "damage_optional_land_search",
            (
                (OP["MAY"], 0, 0),
                (OP["BRANCH"], "search", "done"),
                Label("search"),
                (
                    OP["SEARCH_BASIC_LAND"],
                    LIBRARY_SEARCH["LANDS_EVENT_DAMAGE"],
                    ZONE["battlefield"],
                ),
                Label("done"),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
