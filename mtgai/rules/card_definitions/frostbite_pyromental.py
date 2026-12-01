"""Full Pyromental composes combat draws and every-end-step self-sacrifice."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, KEYWORD, OP, PREDICATE, STEP

SPEC = CardSpec(
    definition=106372,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["TRAMPLE"] | KEYWORD["HASTE"],
    triggers=(
        TriggerSpec(
            208238,
            EVENT["COMBAT_DAMAGE_PLAYER"],
            "pyromental_draw_two",
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
        TriggerSpec(
            1335,
            EVENT["PHASE_BEGAN"],
            "pyromental_sacrifice",
            turn_step=STEP["END"],
        ),
    ),
    programs=(
        EffectProgram(
            "pyromental_draw_two",
            (
                (OP["DRAW_CONTROLLER"], 0, 0),
                (OP["DRAW_CONTROLLER"], 0, 0),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "pyromental_sacrifice",
            ((OP["SACRIFICE_SOURCE"], 0, 0), (OP["END"], 0, 0)),
        ),
    ),
)
