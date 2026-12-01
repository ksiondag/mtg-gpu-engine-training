"""Eye has a typed spell discount and a qualified reveal/hand/shuffle search."""

from mtgai.rules.ability_specs import StaticAbilitySpec
from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import (
    CARD_KIND,
    LIBRARY_SEARCH,
    OP,
    RELATION,
    STATIC_RULE,
    ZONE,
)
from mtgai.rules.subtypes import creature_type_id

SPEC = CardSpec(
    definition=106566,
    kind=CARD_KIND["LAND"],
    program="permanent_spell",
    statics=(
        StaticAbilitySpec(
            6477,
            STATIC_RULE["GENERIC_SPELL_COST"],
            generic_cost=-2,
            relation=RELATION["CONTROLLER"],
            colorless_creature_type=creature_type_id("Eldrazi"),
        ),
    ),
    activations=(
        ActivationSpec(
            6478, ZONE["battlefield"], "{7}", "eye_colorless_creature_search", tap=True
        ),
    ),
    programs=(
        EffectProgram(
            "eye_colorless_creature_search",
            (
                (
                    OP["SEARCH_BASIC_LAND"],
                    LIBRARY_SEARCH["COLORLESS_CREATURE"],
                    ZONE["hand"],
                ),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
