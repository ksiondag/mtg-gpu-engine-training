"""One source listener covers entry or death; hand discard is not a death."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import BasicLandcyclingSpec, CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, KEYWORD, OP, PREDICATE

SPEC = CardSpec(
    definition=106276,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["MENACE"],
    programs=(
        EffectProgram(
            "apex_gain_two",
            ((OP["GAIN_CONTROLLER"], 2, 0), (OP["END"], 0, 0)),
        ),
    ),
    triggers=(
        TriggerSpec(
            208139,
            EVENT["ZONE_CHANGED"],
            "apex_gain_two",
            predicate=PREDICATE["SOURCE_ENTERS_OR_DIES"],
        ),
    ),
    basic_landcycling=(BasicLandcyclingSpec(170331, "{2}"),),
)
