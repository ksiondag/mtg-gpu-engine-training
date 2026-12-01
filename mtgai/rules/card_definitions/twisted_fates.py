"""Destroy a nonland permanent, then counter the independently targeted cohort."""

from mtgai.rules.ability_specs import TargetRolesSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, OP, TARGET_FILTER, TARGET_INFORMATION

SPEC = CardSpec(
    definition=106400,
    kind=CARD_KIND["SORCERY"],
    program="twisted_fates",
    # The source is a sorcery on the stack, so excluding it removes no permanent.
    target_roles=TargetRolesSpec(
        TARGET_FILTER["OTHER_NONLAND_PERMANENT"],
        TARGET_FILTER["PLAYER"],
    ),
    programs=(
        EffectProgram(
            "twisted_fates",
            (
                (OP["DESTROY_TARGET"], TARGET_INFORMATION["CURRENT"], 0),
                (OP["ADD_TARGET_PLAYER_CREATURE_COUNTERS"], 1, 1),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
