"""Exact Pocket Nuisance printing; grouped and per-card discards share events."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, OP, PREDICATE, ZONE

SPEC = CardSpec(
    definition=106482,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    triggers=(
        TriggerSpec(
            ability=176473,
            event=EVENT["ZONE_CHANGED"],
            program="opponent_discards_one",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
        TriggerSpec(
            ability=208366,
            event=EVENT["DISCARDED"],
            program="tinybones_discard_damage",
            predicate=PREDICATE["POSITIVE_AMOUNT"],
        ),
    ),
    programs=(
        EffectProgram(
            "tinybones_discard_damage",
            ((OP["DAMAGE_OPPONENT"], 1, 0), (OP["END"], 0, 0)),
        ),
    ),
)
