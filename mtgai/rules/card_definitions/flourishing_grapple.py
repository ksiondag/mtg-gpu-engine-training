"""Ordered opposing recipient and friendly damage-source target roles."""

from mtgai.rules.ability_specs import TargetRolesSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import (
    CARD_COLOR,
    CARD_KIND,
    OP,
    SELECTED_DAMAGE_OPTION,
    TARGET_FILTER,
    TARGET_FLAG,
)

SPEC = CardSpec(
    definition=106336,
    kind=CARD_KIND["INSTANT"],
    program="flourishing_grapple",
    target_roles=TargetRolesSpec(
        TARGET_FILTER["OPPONENT_CREATURE_OR_PLANESWALKER"]
        | ((CARD_COLOR["RED"] | CARD_COLOR["WHITE"]) << TARGET_FLAG["COLOR_SHIFT"]),
        TARGET_FILTER["FRIENDLY_CREATURE"],
    ),
    programs=(
        EffectProgram(
            "flourishing_grapple",
            (
                (
                    OP["SELECTED_PERMANENT_DAMAGE"],
                    0,
                    SELECTED_DAMAGE_OPTION["REVERSE_ROLES"]
                    | SELECTED_DAMAGE_OPTION["RECIPIENT_ABILITY_LOSS"],
                ),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
