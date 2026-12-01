"""Aerid creates Heartwood before capturing a nontargeted source modifier."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, CARD_TYPE, EVENT, KEYWORD, OP, PREDICATE, ZONE

SPEC = CardSpec(
    definition=106356,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["FLYING"],
    triggers=(
        TriggerSpec(
            208216,
            EVENT["ZONE_CHANGED"],
            "aerid_heartwood",
            predicate=PREDICATE["SOURCE_ENTERS_OR_DIES"],
        ),
    ),
    activations=(
        ActivationSpec(208217, ZONE["battlefield"], "{6}", "aerid_artifact_boost"),
    ),
    programs=(
        EffectProgram(
            "aerid_heartwood", ((OP["CREATE_TOKENS"], 106561, 1), (OP["END"], 0, 0))
        ),
        EffectProgram(
            "aerid_artifact_boost",
            (
                (OP["CREATE_TOKENS"], 106561, 1),
                (OP["COUNT_CONTROLLER_TYPE"], CARD_TYPE["ARTIFACT"], 0),
                (OP["MODIFY_SOURCE_VALUE"], 0, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
