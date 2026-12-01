"""Optional pre-entry behold, Island mana and ordinary paid Jace empowerment."""

from mtgai.rules.card_specs import (
    ActivationSpec,
    CardSpec,
    EffectProgram,
    EntryPolicySpec,
    TapManaAbilitySpec,
)
from mtgai.rules.schema import CARD_KIND, ENTRY_POLICY, OP, SUBTYPE, ZONE

SPEC = CardSpec(
    definition=106436,
    kind=CARD_KIND["LAND"],
    program="permanent_spell",
    entry_policy=EntryPolicySpec(
        208298, ENTRY_POLICY["TAPPED_UNLESS_BEHOLD"], SUBTYPE["JACE"]
    ),
    mana_abilities=(TapManaAbilitySpec(1002, color=1),),
    activations=(
        ActivationSpec(
            208299, ZONE["battlefield"], "{2}{U}", "sanctum_empower_jace", tap=True
        ),
    ),
    programs=(
        EffectProgram(
            "sanctum_empower_jace", ((OP["EMPOWER"], 106555, 2), (OP["END"], 0, 0))
        ),
    ),
)
