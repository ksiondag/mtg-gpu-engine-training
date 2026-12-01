"""Live own-turn first strike and ordinary paid lifetime-bound source pump."""

from mtgai.rules.ability_specs import StaticAbilitySpec
from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, KEYWORD, OP, STATIC_RULE, ZONE

SPEC = CardSpec(
    definition=106325,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "battlecarver_pump", ((OP["MODIFY_SOURCE"], 1, 0), (OP["END"], 0, 0))
        ),
    ),
    activations=(
        ActivationSpec(88126, ZONE["battlefield"], "{1}{R}", "battlecarver_pump"),
    ),
    statics=(
        StaticAbilitySpec(
            ability=121419,
            rule=STATIC_RULE["SELF_CONTROLLER_TURN_KEYWORDS"],
            keywords=KEYWORD["FIRST_STRIKE"],
        ),
    ),
)
