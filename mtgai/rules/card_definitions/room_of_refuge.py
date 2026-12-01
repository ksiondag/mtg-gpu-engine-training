"""Room of Refuge composes entry choice, linked mana and fixed source costs."""

from mtgai.rules.ability_specs import SelfSacrificeCostSpec
from mtgai.rules.card_specs import (
    ActivationSpec,
    CardSpec,
    EffectProgram,
    EntryColorChoiceSpec,
    EntryPolicySpec,
    TapManaAbilitySpec,
)
from mtgai.rules.schema import CARD_KIND, ENTRY_POLICY, OP, TARGET_FILTER, ZONE, F

SPEC = CardSpec(
    definition=106433,
    kind=CARD_KIND["LAND"],
    program="permanent_spell",
    entry_policy=EntryPolicySpec(169790, ENTRY_POLICY["TAPPED"]),
    entry_color_choice=EntryColorChoiceSpec(169790),
    mana_abilities=(TapManaAbilitySpec(2374, chosen_entry_color=True),),
    activations=(
        ActivationSpec(
            208297,
            ZONE["battlefield"],
            "{5}",
            "room_of_refuge_counters",
            target_filter=TARGET_FILTER["CREATURE"],
            source_move_to=ZONE["graveyard"],
            self_sacrifice=SelfSacrificeCostSpec("land"),
            tap=True,
            sorcery_only=True,
        ),
    ),
    programs=(
        EffectProgram(
            "room_of_refuge_counters",
            ((OP["ADD_TARGET_COUNTER"], F["counters"], 2), (OP["END"], 0, 0)),
        ),
    ),
)
