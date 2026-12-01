"""Meticulous Commons composes conditional entry and per-activation W/B mana."""

from mtgai.rules.card_specs import CardSpec, EntryPolicySpec, TapManaAbilitySpec
from mtgai.rules.mana_cost import SYMBOLS
from mtgai.rules.schema import CARD_KIND, ENTRY_POLICY

SPEC = CardSpec(
    definition=106429,
    kind=CARD_KIND["LAND"],
    program="permanent_spell",
    entry_policy=EntryPolicySpec(
        208292, ENTRY_POLICY["TAPPED_UNLESS_CONTROLLER_PLANESWALKER"]
    ),
    mana_abilities=(
        TapManaAbilitySpec(
            ability=18472, color_choices=(1 << SYMBOLS["W"]) | (1 << SYMBOLS["B"])
        ),
    ),
)
