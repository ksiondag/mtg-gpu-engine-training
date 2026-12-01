"""Blue Yuriko composes flash, modal entry, exact graveyard count and grouped look."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import (
    CardSpec,
    EffectProgram,
    SpellModeSpec,
    TriggerModesSpec,
)
from mtgai.rules.schema import (
    CARD_KIND,
    EVENT,
    LOOK,
    OP,
    PREDICATE,
    TARGET_FILTER,
    ZONE,
)

SPEC = CardSpec(
    definition=106471,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    flash=True,
    triggers=(
        TriggerSpec(
            208348,
            EVENT["ZONE_CHANGED"],
            "yuriko_surveil_two",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
    trigger_modes=(
        TriggerModesSpec(
            208348,
            (
                SpellModeSpec(
                    208346, "yuriko_graveyard_debuff", TARGET_FILTER["CREATURE"]
                ),
                SpellModeSpec(208347, "yuriko_surveil_two"),
            ),
        ),
    ),
    programs=(
        EffectProgram(
            "yuriko_graveyard_debuff",
            (
                (OP["COUNT_CONTROLLER_ZONE_CARDS"], ZONE["graveyard"], -1),
                (OP["MODIFY_TARGET_VALUE"], 0, 0),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "yuriko_surveil_two",
            ((OP["LOOK_ONE"], LOOK["SURVEIL"], 2), (OP["END"], 0, 0)),
        ),
    ),
)
