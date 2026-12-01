"""Mind Meanderer composes current subtype vigilance and optional ETB fight."""

from mtgai.rules.ability_specs import (
    ControlledSubtypeSpec,
    StaticAbilitySpec,
    TriggerSpec,
)
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import (
    CARD_KIND,
    CARD_TYPE,
    EVENT,
    KEYWORD,
    OP,
    PREDICATE,
    STATIC_RULE,
    SUBTYPE,
    TARGET_FILTER,
    TARGET_FLAG,
    ZONE,
)

SPEC = CardSpec(
    definition=106379,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["FLYING"],
    programs=(
        EffectProgram(
            "mind_meanderer_fight",
            ((OP["FIGHT_SOURCE_TARGET"], 0, 0), (OP["END"], 0, 0)),
        ),
    ),
    statics=(
        StaticAbilitySpec(
            208246,
            STATIC_RULE["SELF_CONTROLLED_SUBTYPE_KEYWORDS"],
            keywords=KEYWORD["VIGILANCE"],
            controlled_subtype=ControlledSubtypeSpec(
                CARD_TYPE["PLANESWALKER"], SUBTYPE["JACE"]
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            208247,
            EVENT["ZONE_CHANGED"],
            "mind_meanderer_fight",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
            target_filter=TARGET_FILTER["OPPONENT_CREATURE"] | TARGET_FLAG["OPTIONAL"],
        ),
    ),
)
