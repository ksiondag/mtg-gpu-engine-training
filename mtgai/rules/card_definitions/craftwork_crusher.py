"""Full Crusher: one exactly-two-mode entry ability, printed-order effects."""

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
    ZONE,
)

SPEC = CardSpec(
    definition=106362,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["TRAMPLE"],
    triggers=(
        TriggerSpec(
            208229,
            EVENT["ZONE_CHANGED"],
            "crusher_damage",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
    trigger_modes=(
        TriggerModesSpec(
            208229,
            (
                SpellModeSpec(
                    208227, "crusher_damage", TARGET_FILTER["CREATURE_OR_PLANESWALKER"]
                ),
                SpellModeSpec(208228, "crusher_cadet"),
                SpellModeSpec(137955, "draw_one_controller"),
            ),
            minimum=2,
            maximum=2,
        ),
    ),
    programs=(
        EffectProgram(
            "crusher_damage", ((OP["DAMAGE_TARGET"], 4, 0), (OP["END"], 0, 0))
        ),
        EffectProgram(
            "crusher_cadet", ((OP["CREATE_TOKENS"], 106551, 1), (OP["END"], 0, 0))
        ),
    ),
)
