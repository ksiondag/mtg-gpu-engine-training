"""Every player's upkeep uses the captured controller's ordinary token factory."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, OP, STEP

SPEC = CardSpec(
    definition=106353,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    triggers=(
        TriggerSpec(
            208213,
            EVENT["PHASE_BEGAN"],
            "kraken_forest_tentacle",
            turn_step=STEP["UPKEEP"],
        ),
    ),
    programs=(
        EffectProgram(
            "kraken_forest_tentacle",
            ((OP["CREATE_TOKENS"], 106559, 1), (OP["END"], 0, 0)),
        ),
    ),
)
