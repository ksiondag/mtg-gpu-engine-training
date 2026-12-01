"""One or two distinct creatures share a counter group and printed flashback."""

from mtgai.rules.ability_specs import TargetRolesSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram, FlashbackSpec
from mtgai.rules.schema import CARD_KIND, OP, TARGET_FILTER, TARGET_FLAG, F

SPEC = CardSpec(
    definition=106241,
    kind=CARD_KIND["SORCERY"],
    program="predictive_preparations",
    target_roles=TargetRolesSpec(
        TARGET_FILTER["CREATURE"],
        TARGET_FILTER["CREATURE"] | TARGET_FLAG["OPTIONAL"],
        distinct=True,
    ),
    flashback=FlashbackSpec(3430, "{3}{W}"),
    programs=(
        EffectProgram(
            "predictive_preparations",
            (
                (OP["ADD_TARGET_GROUP_COUNTER"], F["counters"], 1),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
