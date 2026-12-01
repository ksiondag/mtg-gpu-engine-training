"""Flash Aura with an attachment grant and an Aura-owned death return."""

from mtgai.rules.ability_specs import AttachedStatsSpec, StaticAbilitySpec, TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import (
    CARD_KIND,
    EVENT,
    KEYWORD,
    OP,
    PREDICATE,
    STATIC_RULE,
    ZONE,
)

SPEC = CardSpec(
    definition=106371,
    kind=CARD_KIND["ENCHANTMENT"],
    program="permanent_spell",
    flash=True,
    enchant_creature=1027,
    statics=(
        StaticAbilitySpec(
            208236,
            STATIC_RULE["ATTACHED_CREATURE_STATS"],
            attached_stats=AttachedStatsSpec(1, 0, KEYWORD["DEATHTOUCH"]),
        ),
    ),
    programs=(
        EffectProgram(
            "return_enchanted_subject",
            ((OP["RETURN_EVENT_SUBJECT"], 0, 0), (OP["END"], 0, 0)),
        ),
    ),
    triggers=(
        TriggerSpec(
            208237,
            EVENT["ZONE_CHANGED"],
            "return_enchanted_subject",
            from_zone=ZONE["battlefield"],
            to_zone=ZONE["graveyard"],
            creature=1,
            predicate=PREDICATE["ENCHANTED_SUBJECT"],
        ),
    ),
)
