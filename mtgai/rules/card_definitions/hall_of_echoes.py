"""Hall composes an exact copy lifetime and independent player legend rule."""

from mtgai.rules.card_specs import (
    ActivationSpec,
    CardSpec,
    EffectProgram,
    TapManaAbilitySpec,
)
from mtgai.rules.mana_cost import SYMBOLS
from mtgai.rules.schema import CARD_KIND, OP, TARGET_FILTER, ZONE

SPEC = CardSpec(
    definition=106424,
    kind=CARD_KIND["LAND"],
    program="permanent_spell",
    mana_abilities=(TapManaAbilitySpec(1152, color=SYMBOLS["C"]),),
    activations=(
        ActivationSpec(
            208293,
            ZONE["battlefield"],
            "{5}",
            "hall_copy_until_end",
            target_filter=TARGET_FILTER["FRIENDLY_CREATURE"],
        ),
    ),
    programs=(
        EffectProgram(
            "hall_copy_until_end",
            (
                (OP["COPY_SOURCE_TARGET_UNTIL_END"], 0, 0),
                (OP["GRANT_CONTROLLER_LEGEND_EXEMPT"], 0, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
