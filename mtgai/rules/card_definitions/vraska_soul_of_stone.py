"""Live artifact-creature vigilance and one existing Sculpture per actual cast."""

from mtgai.rules.ability_specs import StaticAbilitySpec, TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import (
    CARD_KIND,
    CARD_TYPE,
    EVENT,
    KEYWORD,
    OP,
    RELATION,
    STATIC_RULE,
)

SPEC = CardSpec(
    definition=106522,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    statics=(
        StaticAbilitySpec(
            208419,
            STATIC_RULE["CONTROLLER_TYPED_KEYWORDS"],
            keywords=KEYWORD["VIGILANCE"],
            recipient_types=CARD_TYPE["ARTIFACT"] | CARD_TYPE["CREATURE"],
        ),
    ),
    triggers=(
        TriggerSpec(
            208420,
            EVENT["SPELL_CAST"],
            "vraska_sculpture",
            creature=0,
            relation=RELATION["CONTROLLER"],
        ),
    ),
    programs=(
        EffectProgram(
            "vraska_sculpture",
            ((OP["CREATE_TOKENS"], 106563, 1), (OP["END"], 0, 0)),
        ),
    ),
)
