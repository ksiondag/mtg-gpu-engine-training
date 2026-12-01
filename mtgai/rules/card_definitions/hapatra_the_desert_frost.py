"""Hapatra composes optional opponent tap/stun and unrestricted paid untap."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import (
    CARD_KIND,
    EVENT,
    OP,
    PREDICATE,
    TARGET_FILTER,
    TARGET_FLAG,
    ZONE,
    F,
)

SPEC = CardSpec(
    definition=106460,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "hapatra_frost",
            (
                (OP["UNTAP_TARGET"], 0, 1),
                (OP["ADD_TARGET_COUNTER"], F["stun_counters"], 1),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "hapatra_untap",
            ((OP["UNTAP_TARGET"], 0, 0), (OP["END"], 0, 0)),
        ),
    ),
    triggers=(
        TriggerSpec(
            208333,
            EVENT["ZONE_CHANGED"],
            "hapatra_frost",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
            target_filter=TARGET_FILTER["OPPONENT_CREATURE"] | TARGET_FLAG["OPTIONAL"],
        ),
    ),
    activations=(
        ActivationSpec(
            208334,
            ZONE["battlefield"],
            "{2}{U}",
            "hapatra_untap",
            target_filter=TARGET_FILTER["CREATURE"],
        ),
    ),
)
