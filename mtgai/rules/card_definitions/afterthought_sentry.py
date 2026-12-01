"""Sentry composes temporary flying and optional physical graveyard-card exile."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import (
    CARD_KIND,
    EVENT,
    KEYWORD,
    OP,
    PREDICATE,
    TARGET_FILTER,
    TARGET_FLAG,
    ZONE,
)

SPEC = CardSpec(
    definition=106411,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "sentry_flying",
            ((OP["GRANT_SOURCE_KEYWORDS"], KEYWORD["FLYING"], 0), (OP["END"], 0, 0)),
        ),
        EffectProgram(
            "sentry_exile",
            ((OP["MOVE_TARGET"], ZONE["graveyard"], ZONE["exile"]), (OP["END"], 0, 0)),
        ),
    ),
    activations=(ActivationSpec(88245, ZONE["battlefield"], "{2}", "sentry_flying"),),
    triggers=(
        TriggerSpec(
            208282,
            EVENT["ATTACK_DECLARED"],
            "sentry_exile",
            predicate=PREDICATE["SOURCE_SUBJECT"],
            target_filter=TARGET_FILTER["ANY_GRAVEYARD_CARD"] | TARGET_FLAG["OPTIONAL"],
        ),
    ),
)
