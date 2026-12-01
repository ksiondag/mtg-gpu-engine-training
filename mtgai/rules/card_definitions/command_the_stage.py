"""Command composes exact token-result exclusion and prior-turn graveyard return."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, CONDITION, EVENT, OP, STEP, ZONE
from mtgai.rules.subtypes import creature_type_id

SPEC = CardSpec(
    definition=106307,
    kind=CARD_KIND["SORCERY"],
    program="command_the_stage",
    programs=(
        EffectProgram(
            "command_the_stage",
            (
                (OP["CREATE_TOKEN_RESULT"], 106551, 0),
                (
                    OP["ADD_OTHER_CONTROLLED_TOKEN_TYPE_COUNTERS"],
                    creature_type_id("Wizard"),
                    1,
                ),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "return_graveyard_source_to_hand",
            (
                (OP["MOVE_SOURCE"], ZONE["graveyard"], ZONE["hand"]),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            208169,
            EVENT["PHASE_BEGAN"],
            "return_graveyard_source_to_hand",
            turn_step=STEP["UPKEEP"],
            source_zone=ZONE["graveyard"],
            condition=CONDITION["OPPONENT_NONCOMBAT_DAMAGE_LAST_TURN"],
        ),
    ),
)
