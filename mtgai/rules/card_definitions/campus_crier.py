"""Campus Crier: source self-exile is a cost; Empower is the independent effect."""

from mtgai.rules.card_specs import ActivationSpec, CardSpec
from mtgai.rules.schema import CARD_KIND, ZONE

SPEC = CardSpec(
    definition=106229,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    activations=(
        ActivationSpec(
            ability=208085,
            source_zone=ZONE["graveyard"],
            cost="{1}",
            source_move_to=ZONE["exile"],
            program="empower_jace_two",
        ),
    ),
)
