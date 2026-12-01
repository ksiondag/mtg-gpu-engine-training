"""Named Lotus artifact-token profile with immediate chosen-color mana."""

from mtgai.rules.card_specs import CardSpec, TapManaAbilitySpec
from mtgai.rules.schema import CARD_KIND

SPEC = CardSpec(
    definition=106562,
    kind=CARD_KIND["ARTIFACT"],
    program="permanent_spell",
    mana_abilities=(
        TapManaAbilitySpec(ability=95052, amount=3, color_choices=31, sacrifice=True),
    ),
)
