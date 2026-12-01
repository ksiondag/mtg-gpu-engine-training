"""Two printed prowess occurrences and opponent targeting compose shared services."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec
from mtgai.rules.schema import CARD_KIND, EVENT, KEYWORD, PREDICATE, RELATION

SPEC = CardSpec(
    definition=106464,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["FLYING"],
    triggers=(
        TriggerSpec(
            137,
            EVENT["SPELL_CAST"],
            "cryotheory_prowess",
            creature=0,
            relation=RELATION["CONTROLLER"],
            printed_occurrence=1,
        ),
        TriggerSpec(
            137,
            EVENT["SPELL_CAST"],
            "cryotheory_prowess",
            creature=0,
            relation=RELATION["CONTROLLER"],
            printed_occurrence=2,
        ),
        TriggerSpec(
            174461,
            EVENT["BECOMES_TARGET"],
            "draw_one_controller",
            relation=RELATION["OPPONENT"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
)
