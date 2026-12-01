"""Replicate composes repeated cast cost, standard spell copying and stack counter."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram, ReplicateSpec
from mtgai.rules.schema import CARD_KIND, EVENT, OP, PREDICATE, TARGET_FILTER, ZONE

SPEC = CardSpec(
    definition=106569,
    kind=CARD_KIND["INSTANT"],
    program="consign_counter",
    target_filter=TARGET_FILTER["TRIGGERED_ABILITY_OR_COLORLESS_SPELL"],
    replicate=ReplicateSpec(172224, 1),
    programs=(
        EffectProgram(
            "consign_counter", ((OP["COUNTER_TARGET_SPELL"], 0, 0), (OP["END"], 0, 0))
        ),
        EffectProgram(
            "replicate_copies", ((OP["COPY_EVENT_SPELL"], 1, 0), (OP["END"], 0, 0))
        ),
    ),
    triggers=(
        TriggerSpec(
            172224,
            EVENT["SPELL_CAST"],
            "replicate_copies",
            source_zone=ZONE["stack"],
            predicate=PREDICATE["REPLICATE_CAST"],
        ),
    ),
)
