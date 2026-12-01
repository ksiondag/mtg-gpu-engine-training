"""Memory Trap composes an ordinary ETB and the shared CR 610.3 service."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, OP, PREDICATE, TARGET_FILTER, ZONE

SPEC = CardSpec(
    definition=106240,
    kind=CARD_KIND["ENCHANTMENT"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "memory_trap_exile",
            (
                (OP["EXILE_TARGET_UNTIL_SOURCE_LEAVES"], 0, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            ability=176387,
            event=EVENT["ZONE_CHANGED"],
            program="memory_trap_exile",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
            target_filter=TARGET_FILTER["OPPONENT_NONLAND_PERMANENT"],
        ),
    ),
)
