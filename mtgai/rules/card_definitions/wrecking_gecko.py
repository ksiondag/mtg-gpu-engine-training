"""Ward and paid source pump/trample compose existing lifetime services."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, KEYWORD, OP, PREDICATE, RELATION, ZONE

SPEC = CardSpec(
    definition=106355,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "gecko_pump",
            (
                (OP["MODIFY_SOURCE"], 4, 4),
                (OP["GRANT_SOURCE_KEYWORDS"], KEYWORD["TRAMPLE"], 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    activations=(
        ActivationSpec(208215, ZONE["battlefield"], "{6}{G}{G}", "gecko_pump"),
    ),
    triggers=(
        TriggerSpec(
            141939,
            EVENT["BECOMES_TARGET"],
            "ward_two",
            relation=RELATION["OPPONENT"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
)
