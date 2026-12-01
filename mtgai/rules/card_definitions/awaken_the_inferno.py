"""Opposing damage, an independent optional own counter, and basic landcycling."""

from mtgai.rules.ability_specs import TargetRolesSpec
from mtgai.rules.card_specs import BasicLandcyclingSpec, CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, OP, TARGET_FILTER, TARGET_FLAG

SPEC = CardSpec(
    definition=106304,
    kind=CARD_KIND["SORCERY"],
    program="awaken_the_inferno",
    target_roles=TargetRolesSpec(
        TARGET_FILTER["OPPONENT_CREATURE_OR_PLANESWALKER"],
        TARGET_FILTER["FRIENDLY_CREATURE"] | TARGET_FLAG["OPTIONAL"],
    ),
    basic_landcycling=(BasicLandcyclingSpec(170331, "{2}"),),
    programs=(
        EffectProgram(
            "awaken_the_inferno",
            (
                (OP["DAMAGE_TARGET"], 6, 0),
                (OP["ADD_TARGET_ROLE_PLUS_COUNTER"], 1, 1),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
