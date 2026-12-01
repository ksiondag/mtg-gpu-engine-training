"""X announcement, power-only domain and distinct-name basic-library search."""

from mtgai.rules.ability_specs import DomainPowerSpec, TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, LIBRARY_SEARCH, OP, PREDICATE, ZONE

SPEC = CardSpec(
    definition=106503,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    characteristic_pt=DomainPowerSpec(ability=152856),
    programs=(
        EffectProgram(
            "domain_basic_names_search",
            (
                (
                    OP["SEARCH_BASIC_LAND"],
                    LIBRARY_SEARCH["DISTINCT_BASIC_NAMES_X"],
                    ZONE["hand"],
                ),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            208392,
            EVENT["ZONE_CHANGED"],
            "domain_basic_names_search",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
)
