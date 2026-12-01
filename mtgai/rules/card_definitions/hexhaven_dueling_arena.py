"""Full Dueling Arena composes mana, actual turn history and target preparation."""

from mtgai.rules.card_specs import (
    ActivationSpec,
    CardSpec,
    EffectProgram,
    TapManaAbilitySpec,
)
from mtgai.rules.schema import CARD_KIND, OP, TARGET_FILTER, ZONE

SPEC = CardSpec(
    definition=106426,
    kind=CARD_KIND["LAND"],
    program="permanent_spell",
    mana_abilities=(TapManaAbilitySpec(1152, color=5),),
    activations=(
        ActivationSpec(
            208294,
            ZONE["battlefield"],
            "{2}",
            "dueling_prepare_target",
            target_filter=TARGET_FILTER["CREATURE_ATTACKED_THIS_TURN"],
            tap=True,
            sorcery_only=True,
        ),
        ActivationSpec(
            208295,
            ZONE["battlefield"],
            "{4}",
            "dueling_prepare_target",
            target_filter=TARGET_FILTER["CREATURE"],
            tap=True,
        ),
    ),
    programs=(
        EffectProgram(
            "dueling_prepare_target", ((OP["PREPARE_TARGET"], 0, 0), (OP["END"], 0, 0))
        ),
    ),
)
