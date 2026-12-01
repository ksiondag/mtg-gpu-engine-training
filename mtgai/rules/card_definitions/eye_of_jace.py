"""Upkeep surveil, followed by the current controller's graveyard threshold."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.programs import Label
from mtgai.rules.schema import CARD_KIND, EVENT, LOOK, OP, RELATION, STEP, ZONE

SPEC = CardSpec(
    definition=106415,
    kind=CARD_KIND["ARTIFACT"],
    program="permanent_spell",
    triggers=(
        TriggerSpec(
            208288,
            EVENT["PHASE_BEGAN"],
            "eye_of_jace_upkeep",
            turn_step=STEP["UPKEEP"],
            relation=RELATION["CONTROLLER"],
        ),
    ),
    programs=(
        EffectProgram(
            "eye_of_jace_upkeep",
            (
                (OP["LOOK_ONE"], LOOK["SURVEIL"], 1),
                (OP["READ_CONTROLLER_ZONE_THRESHOLD"], ZONE["graveyard"], 7),
                (OP["BRANCH"], "payoff", "done"),
                Label("payoff"),
                (OP["SACRIFICE_SOURCE"], 0, 0),
                (OP["DAMAGE_OPPONENT"], 2, 0),
                (OP["GAIN_CONTROLLER"], 2, 0),
                Label("done"),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
