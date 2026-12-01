"""Puppetbeast composes token entry, another-artifact cost and keyword choice."""

from mtgai.rules.ability_specs import SelectedSacrificeCostSpec, TriggerSpec
from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import (
    CARD_KIND,
    CARD_TYPE,
    EVENT,
    KEYWORD,
    OP,
    PREDICATE,
    ZONE,
    F,
)

SPEC = CardSpec(
    definition=106342,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    triggers=(
        TriggerSpec(
            208201,
            EVENT["ZONE_CHANGED"],
            "puppetbeast_heartwood",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
    activations=(
        ActivationSpec(
            208202,
            ZONE["battlefield"],
            "{1}",
            "puppetbeast_counter_keyword",
            selected_sacrifice=SelectedSacrificeCostSpec(
                CARD_TYPE["ARTIFACT"], other=True
            ),
        ),
    ),
    programs=(
        EffectProgram(
            "puppetbeast_heartwood",
            ((OP["CREATE_TOKENS"], 106561, 1), (OP["END"], 0, 0)),
        ),
        EffectProgram(
            "puppetbeast_counter_keyword",
            (
                (OP["ADD_COUNTER"], F["counters"], 1),
                (
                    OP["CHOOSE_SOURCE_KEYWORD"],
                    KEYWORD["TRAMPLE"] | KEYWORD["HEXPROOF"] | KEYWORD["HASTE"],
                    0,
                ),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
