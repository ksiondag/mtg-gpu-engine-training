"""Red Jiang composes ordered looting, all-turn history and event lifetime."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, KEYWORD, OP, PREDICATE, RELATION, F

SPEC = CardSpec(
    definition=106491,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["MENACE"],
    triggers=(
        TriggerSpec(
            ability=208378,
            event=EVENT["ATTACK_DECLARED"],
            program="jiang_alone_loot_counters",
            relation=RELATION["CONTROLLER"],
            predicate=PREDICATE["ATTACKS_PLAYER_ALONE"],
        ),
    ),
    programs=(
        EffectProgram(
            "jiang_alone_loot_counters",
            (
                (OP["DISCARD_CONTROLLER"], 0, 0),
                (OP["DRAW_CONTROLLER"], 0, 0),
                (OP["READ_CONTROLLER_DISCARD_HISTORY"], 0, 0),
                (OP["ADD_EVENT_SUBJECT_COUNTER_VALUE"], F["counters"], 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
