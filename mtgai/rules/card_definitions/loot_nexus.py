"""One immediate chosen-color mana ability counts distinct current powers."""

from mtgai.rules.card_specs import CardSpec, TapManaAbilitySpec
from mtgai.rules.schema import CARD_KIND

SPEC = CardSpec(
    definition=106507,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    mana_abilities=(
        TapManaAbilitySpec(172005, color_choices=31, distinct_power_amount=True),
    ),
)
