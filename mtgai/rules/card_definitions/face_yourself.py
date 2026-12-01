"""A resolved player cohort uses copiable token entry with intrinsic exceptions."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.programs import ProgramRef
from mtgai.rules.schema import (
    CARD_KIND,
    CONDITION,
    EVENT,
    KEYWORD,
    OP,
    SOURCE_BINDING,
    STEP,
    TARGET_FILTER,
)

SPEC = CardSpec(
    definition=106313,
    kind=CARD_KIND["SORCERY"],
    program="face_yourself_copies",
    target_filter=TARGET_FILTER["PLAYER"],
    triggers=(
        TriggerSpec(
            208175,
            EVENT["PHASE_BEGAN"],
            "face_copy_sacrifice",
            turn_step=STEP["END"],
            condition=CONDITION["CONTROLLER_NO_PLANESWALKER"],
            source_binding=SOURCE_BINDING["COPIABLE_ADDITION"],
            granting_ability=208176,
        ),
    ),
    programs=(
        EffectProgram(
            "face_yourself_copies",
            (
                (
                    OP["COPY_TARGET_PLAYER_CREATURES"],
                    KEYWORD["HASTE"],
                    ProgramRef("face_copy_sacrifice"),
                ),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "face_copy_sacrifice", ((OP["SACRIFICE_SOURCE"], 0, 0), (OP["END"], 0, 0))
        ),
    ),
)
