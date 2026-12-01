"""Slow lands compose the shared two-other-land entry rule and a two-color tap."""

from mtgai.rules.card_specs import CardSpec, EntryPolicySpec, TapManaAbilitySpec
from mtgai.rules.mana_cost import SYMBOLS
from mtgai.rules.schema import CARD_KIND, ENTRY_POLICY

SPEC = CardSpec(
    definition=106421,
    kind=CARD_KIND["LAND"],
    program="permanent_spell",
    entry_policy=EntryPolicySpec(
        145461, ENTRY_POLICY["TAPPED_UNLESS_CONTROLLER_TWO_OTHER_LANDS"]
    ),
    mana_abilities=(
        TapManaAbilitySpec(
            ability=1209, color_choices=(1 << SYMBOLS["W"]) | (1 << SYMBOLS["U"])
        ),
    ),
)
