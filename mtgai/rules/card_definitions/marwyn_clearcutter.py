"""Marwyn composes a selected permanent sacrifice cost with the ordinary draw service."""

from mtgai.rules.ability_specs import SelectedSacrificeCostSpec
from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, CARD_TYPE, OP, ZONE

SPEC = CardSpec(
    definition=106494,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    activations=(
        ActivationSpec(
            ability=208381,
            source_zone=ZONE["battlefield"],
            cost="{2}",
            tap=True,
            selected_sacrifice=SelectedSacrificeCostSpec(
                CARD_TYPE["ARTIFACT"] | CARD_TYPE["LAND"]
            ),
            program="marwyn_draw",
        ),
    ),
    programs=(
        EffectProgram(
            "marwyn_draw",
            ((OP["DRAW_CONTROLLER"], 0, 0), (OP["END"], 0, 0)),
        ),
    ),
)
