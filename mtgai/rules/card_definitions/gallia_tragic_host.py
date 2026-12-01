"""Menace plus an independent graveyard return paid with another card."""

from mtgai.rules.ability_specs import SelectedOtherGraveyardCreatureExileCostSpec
from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, KEYWORD, OP, ZONE

SPEC = CardSpec(
    definition=106473,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["MENACE"],
    activations=(
        ActivationSpec(
            208350,
            ZONE["graveyard"],
            "{4}{B}",
            "gallia_tragic_return",
            selected_other_graveyard_creature_exile=SelectedOtherGraveyardCreatureExileCostSpec(),
        ),
    ),
    programs=(
        EffectProgram(
            "gallia_tragic_return",
            (
                (OP["RETURN_GRAVEYARD_WITH_COUNTERS"], 1, 1),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
