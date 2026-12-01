"""Full Volume: any-color tap mana and two-mana tap/selected-discard draw."""

from mtgai.rules.ability_specs import SelectedDiscardCostSpec
from mtgai.rules.card_specs import ActivationSpec, CardSpec, TapManaAbilitySpec
from mtgai.rules.schema import CARD_KIND, ZONE

SPEC = CardSpec(
    definition=106419,
    kind=CARD_KIND["ARTIFACT"],
    program="permanent_spell",
    mana_abilities=(TapManaAbilitySpec(ability=1055, color_choices=31),),
    activations=(
        ActivationSpec(
            ability=208291,
            source_zone=ZONE["battlefield"],
            cost="{2}",
            program="draw_one_controller",
            tap=True,
            selected_discard=SelectedDiscardCostSpec(),
        ),
    ),
)
