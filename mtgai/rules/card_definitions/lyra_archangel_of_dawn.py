"""Each life-gain occurrence counters current controlled Angel permanents."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, KEYWORD, OP, RELATION, SUBTYPE

SPEC = CardSpec(
    definition=106446,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["FLYING"],
    triggers=(
        TriggerSpec(
            208312,
            EVENT["LIFE_GAINED"],
            "lyra_angel_counters",
            relation=RELATION["CONTROLLER"],
        ),
    ),
    programs=(
        EffectProgram(
            "lyra_angel_counters",
            (
                (OP["ADD_CONTROLLER_SUBTYPE_COUNTERS"], SUBTYPE["ANGEL"], 1),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
