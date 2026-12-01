"""Complete Loot printing using shared assignment and cost services."""

from mtgai.rules.ability_specs import (
    GraveyardThresholdActivationSpec,
    SelectedSacrificeCostSpec,
    StaticAbilitySpec,
)
from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, CARD_TYPE, OP, STATIC_RULE, ZONE

SPEC = CardSpec(
    definition=106477,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    statics=(
        StaticAbilitySpec(
            ability=208358,
            rule=STATIC_RULE["SELF_NEGATIVE_POWER_POSITIVE_COMBAT_DAMAGE"],
        ),
    ),
    activations=(
        ActivationSpec(
            ability=208359,
            source_zone=ZONE["battlefield"],
            cost="",
            program="loot_reduce_power",
            selected_sacrifice=SelectedSacrificeCostSpec(
                types=CARD_TYPE["CREATURE"] | CARD_TYPE["PLANESWALKER"],
                other=True,
            ),
            graveyard_threshold=GraveyardThresholdActivationSpec(),
        ),
    ),
    programs=(
        EffectProgram(
            "loot_reduce_power", ((OP["MODIFY_SOURCE"], -2, 0), (OP["END"], 0, 0))
        ),
    ),
)
