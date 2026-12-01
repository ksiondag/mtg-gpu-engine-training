"""Marwyn composes controlled-land protection and own graveyard land return."""

from mtgai.rules.ability_specs import StaticAbilitySpec
from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, KEYWORD, OP, STATIC_RULE, TARGET_FILTER, ZONE

SPEC = CardSpec(
    definition=106508,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    statics=(
        StaticAbilitySpec(
            208398,
            STATIC_RULE["CONTROLLER_LAND_KEYWORDS"],
            keywords=KEYWORD["HEXPROOF"],
        ),
    ),
    activations=(
        ActivationSpec(
            208399,
            ZONE["battlefield"],
            "{2}",
            "marwyn_return_land",
            target_filter=TARGET_FILTER["OWN_GRAVEYARD_LAND_CARD"],
        ),
    ),
    programs=(
        EffectProgram(
            "marwyn_return_land",
            ((OP["MOVE_TARGET"], ZONE["graveyard"], ZONE["hand"]), (OP["END"], 0, 0)),
        ),
    ),
)
