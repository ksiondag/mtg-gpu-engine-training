"""A creature Aura composes attachment, ability removal and an ETB relation."""

from mtgai.rules.ability_specs import StaticAbilitySpec, TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, OP, PREDICATE, STATIC_RULE, ZONE

SPEC = CardSpec(
    definition=106257,
    kind=CARD_KIND["ENCHANTMENT"],
    program="permanent_spell",
    enchant_creature=1027,
    programs=(
        EffectProgram(
            "coursework_etb",
            (
                (OP["UNTAP_TARGET"], 2, 1),
                (OP["PREPARE_SOURCE"], 1, 2),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            208115,
            EVENT["ZONE_CHANGED"],
            "coursework_etb",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
    statics=(
        StaticAbilitySpec(205097, STATIC_RULE["ENCHANTED_CREATURE_RESTRICTIONS"]),
    ),
)
