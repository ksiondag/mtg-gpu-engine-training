"""Full Hallway Heckler: prepared inset and selected hand-card tap cost."""

from mtgai.rules.ability_specs import SelectedDiscardCostSpec
from mtgai.rules.card_specs import ActivationSpec, CardSpec, PreparationSpec
from mtgai.rules.schema import CARD_KIND, ZONE

SPEC = CardSpec(
    definition=106315,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    preparation=PreparationSpec(face=106316, enters_ability=204300),
    activations=(
        ActivationSpec(
            ability=2091,
            source_zone=ZONE["battlefield"],
            cost="",
            program="draw_one_controller",
            tap=True,
            selected_discard=SelectedDiscardCostSpec(),
        ),
    ),
)
