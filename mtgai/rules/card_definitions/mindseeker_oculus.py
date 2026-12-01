"""Oculus composes source entry with the existing Jace Empower service."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, OP, PREDICATE, ZONE

SPEC = CardSpec(
    definition=106259,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "oculus_empower_jace",
            ((OP["EMPOWER"], 106555, 4), (OP["END"], 0, 0)),
        ),
    ),
    triggers=(
        TriggerSpec(
            ability=208118,
            event=EVENT["ZONE_CHANGED"],
            program="oculus_empower_jace",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
)
