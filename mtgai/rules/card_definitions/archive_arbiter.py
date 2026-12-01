"""Archive Arbiter composes exact noncreature/nonland targeting and modal entry."""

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
    KEYWORD,
    OP,
    PREDICATE,
    TARGET_FILTER,
    TARGET_INFORMATION,
    ZONE,
)

SPEC = CardSpec(
    definition=106412,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["FLYING"],
    triggers=(
        TriggerSpec(
            208284,
            EVENT["ZONE_CHANGED"],
            "archive_gain_four",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
    trigger_modes=(
        TriggerModesSpec(
            208284,
            (
                SpellModeSpec(
                    208283,
                    "archive_destroy",
                    TARGET_FILTER["NONCREATURE_NONLAND_PERMANENT"],
                ),
                SpellModeSpec(121504, "archive_gain_four"),
            ),
        ),
    ),
    programs=(
        EffectProgram(
            "archive_destroy",
            (
                (OP["DESTROY_TARGET"], TARGET_INFORMATION["CURRENT"], 0),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "archive_gain_four", ((OP["GAIN_CONTROLLER"], 4, 0), (OP["END"], 0, 0))
        ),
    ),
)
