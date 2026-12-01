"""Gallia composes intrinsic haste, other-recipient grants and entry targets."""

from mtgai.rules.ability_specs import RecipientCounterSpec, StaticAbilitySpec
from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import (
    CARD_KIND,
    KEYWORD,
    OP,
    STATIC_RULE,
    TARGET_FILTER,
    ZONE,
    F,
)

SPEC = CardSpec(
    definition=106490,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["HASTE"],
    statics=(
        StaticAbilitySpec(
            ability=20019,
            rule=STATIC_RULE["CONTROLLER_CREATURE_KEYWORDS"],
            keywords=KEYWORD["HASTE"],
            recipient_counter=RecipientCounterSpec(F["counters"]),
            recipient_excludes_source=True,
        ),
    ),
    activations=(
        ActivationSpec(
            208377,
            ZONE["battlefield"],
            "{1}{R}",
            "gallia_entry_counter",
            target_filter=TARGET_FILTER["CREATURE_ENTERED_THIS_TURN"],
            tap=True,
        ),
    ),
    programs=(
        EffectProgram(
            "gallia_entry_counter",
            (
                (OP["ADD_TARGET_COUNTER"], F["counters"], 1),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
