"""Heartstring Puller composes Trample, ordinary entry and its own Cadet trigger."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, KEYWORD, OP, PREDICATE, RELATION, ZONE

SPEC = CardSpec(
    definition=106317,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["TRAMPLE"],
    programs=(
        EffectProgram(
            "heartstring_cadet", ((OP["CREATE_TOKENS"], 106551, 1), (OP["END"], 0, 0))
        ),
    ),
    triggers=(
        TriggerSpec(
            208180,
            EVENT["ZONE_CHANGED"],
            "heartstring_cadet",
            relation=RELATION["CONTROLLER"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
            to_zone=ZONE["battlefield"],
        ),
    ),
)
