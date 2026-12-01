"""Completed cast qualification and the existing source-lifetime turn quota."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec
from mtgai.rules.schema import CARD_KIND, EVENT, KEYWORD, PREDICATE, RELATION

SPEC = CardSpec(
    definition=106441,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["FIRST_STRIKE"],
    triggers=(
        TriggerSpec(
            208304,
            EVENT["SPELL_CAST"],
            "draw_one_controller",
            relation=RELATION["CONTROLLER"],
            predicate=PREDICATE["EQUIPMENT_OR_CONTROLLED_CREATURE_TARGET_CAST"],
            per_turn_limit=1,
        ),
    ),
)
