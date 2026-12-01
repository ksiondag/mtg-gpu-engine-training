"""Entry-chosen X damage and the ordinary controller-creature trample grant."""

from mtgai.rules.ability_specs import StaticAbilitySpec, TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import (
    CARD_KIND,
    EVENT,
    KEYWORD,
    OP,
    PREDICATE,
    STATIC_RULE,
    TARGET_FILTER,
    ZONE,
)

SPEC = CardSpec(
    definition=106302,
    kind=CARD_KIND["ENCHANTMENT"],
    program="permanent_spell",
    triggers=(
        TriggerSpec(
            208166,
            EVENT["ZONE_CHANGED"],
            "entry_x_damage_target",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
            target_filter=TARGET_FILTER["ANY_TARGET"],
        ),
    ),
    programs=(
        EffectProgram(
            "entry_x_damage_target",
            (
                (OP["DAMAGE_TARGET_CHOSEN_X"], 0, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    statics=(
        StaticAbilitySpec(
            ability=3523,
            rule=STATIC_RULE["CONTROLLER_CREATURE_KEYWORDS"],
            keywords=KEYWORD["TRAMPLE"],
        ),
    ),
)
