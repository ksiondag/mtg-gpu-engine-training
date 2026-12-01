"""Innovative Commons composes conditional entry and per-activation U/R mana."""

from mtgai.rules.card_specs import CardSpec, EntryPolicySpec, TapManaAbilitySpec
from mtgai.rules.mana_cost import SYMBOLS
from mtgai.rules.schema import CARD_KIND, ENTRY_POLICY

SPEC = CardSpec(
    definition=106427,
    kind=CARD_KIND["LAND"],
    program="permanent_spell",
    entry_policy=EntryPolicySpec(
        208292, ENTRY_POLICY["TAPPED_UNLESS_CONTROLLER_PLANESWALKER"]
    ),
    mana_abilities=(
        TapManaAbilitySpec(
            ability=1039, color_choices=(1 << SYMBOLS["U"]) | (1 << SYMBOLS["R"])
        ),
    ),
)
