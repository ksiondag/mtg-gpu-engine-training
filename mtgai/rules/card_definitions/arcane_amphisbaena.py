"""Amphisbaena composes deathtouch, self-entry and the shared Empower service."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, KEYWORD, OP, PREDICATE, ZONE

SPEC = CardSpec(
    definition=106330,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["DEATHTOUCH"],
    programs=(
        EffectProgram(
            "empower_jace_two",
            (
                (OP["EMPOWER"], 106555, 2),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            ability=208187,
            event=EVENT["ZONE_CHANGED"],
            program="empower_jace_two",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
)
