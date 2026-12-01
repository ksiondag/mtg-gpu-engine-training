"""Unrestricted private search, shuffle, then an environment random discard."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, KEYWORD, OP, PREDICATE, ZONE

SPEC = CardSpec(
    definition=106309,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["FLYING"] | KEYWORD["TRAMPLE"],
    programs=(
        EffectProgram(
            "demon_private_search_random_discard",
            (
                (OP["SEARCH_BASIC_LAND"], 0, ZONE["hand"]),
                (OP["RANDOM_DISCARD_CONTROLLER"], 0, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            208171,
            EVENT["ZONE_CHANGED"],
            "demon_private_search_random_discard",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
)
