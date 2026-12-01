"""One counter per complete qualifying cast, on this source lifetime."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, KEYWORD, OP, PREDICATE, RELATION, F

SPEC = CardSpec(
    definition=106472,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["FIRST_STRIKE"],
    programs=(
        EffectProgram(
            "danitha_agony_counter",
            ((OP["ADD_COUNTER"], F["counters"], 1), (OP["END"], 0, 0)),
        ),
    ),
    triggers=(
        TriggerSpec(
            208349,
            EVENT["SPELL_CAST"],
            "danitha_agony_counter",
            relation=RELATION["CONTROLLER"],
            predicate=PREDICATE["OPPONENT_OR_OPPONENT_CREATURE_TARGET_CAST"],
        ),
    ),
)
