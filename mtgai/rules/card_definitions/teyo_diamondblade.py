"""Teyo composes Flash, own-permanent deathtouch and independent current types."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.programs import Label
from mtgai.rules.schema import (
    CARD_KIND,
    CARD_TYPE,
    EVENT,
    KEYWORD,
    OP,
    PREDICATE,
    TARGET_FILTER,
    ZONE,
    F,
)

SPEC = CardSpec(
    definition=106481,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    flash=True,
    programs=(
        EffectProgram(
            "teyo_diamondblade",
            (
                (OP["GRANT_TARGET_KEYWORDS"], KEYWORD["DEATHTOUCH"], 0),
                (OP["READ_TARGET_TRAITS"], CARD_TYPE["CREATURE"], 0),
                (OP["BRANCH"], "creature", "walker_test"),
                Label("creature"),
                (OP["ADD_TARGET_COUNTER"], F["counters"], 1),
                Label("walker_test"),
                (OP["READ_TARGET_TRAITS"], CARD_TYPE["PLANESWALKER"], 0),
                (OP["BRANCH"], "walker", "done"),
                Label("walker"),
                (OP["ADD_TARGET_COUNTER"], F["loyalty"], 1),
                Label("done"),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            ability=208365,
            event=EVENT["ZONE_CHANGED"],
            program="teyo_diamondblade",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
            target_filter=TARGET_FILTER["FRIENDLY_PERMANENT"],
        ),
    ),
)
