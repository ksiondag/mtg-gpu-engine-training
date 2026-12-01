"""Every actual noncreature cast makes an existing Thopter; live Thopters gain haste."""

from mtgai.rules.ability_specs import StaticAbilitySpec, TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import (
    CARD_KIND,
    EVENT,
    KEYWORD,
    OP,
    RELATION,
    STATIC_RULE,
    SUBTYPE,
)

SPEC = CardSpec(
    definition=106520,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    statics=(
        StaticAbilitySpec(
            167256,
            STATIC_RULE["CONTROLLER_CREATURE_KEYWORDS"],
            keywords=KEYWORD["HASTE"],
            recipient_subtype=SUBTYPE["THOPTER"],
        ),
    ),
    triggers=(
        TriggerSpec(
            208417,
            EVENT["SPELL_CAST"],
            "saheeli_thopter",
            creature=0,
            relation=RELATION["CONTROLLER"],
        ),
    ),
    programs=(
        EffectProgram(
            "saheeli_thopter",
            ((OP["CREATE_TOKENS"], 106564, 1), (OP["END"], 0, 0)),
        ),
    ),
)
