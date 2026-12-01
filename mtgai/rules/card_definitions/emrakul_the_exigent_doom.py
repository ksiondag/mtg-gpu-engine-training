"""Exact Exigent Doom: cast untap, sacrifice ward and linked exile grant."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import (
    ActivationSpec,
    CardSpec,
    EffectProgram,
    TapManaAbilitySpec,
)
from mtgai.rules.schema import (
    CARD_KIND,
    CARD_TYPE,
    EVENT,
    KEYWORD,
    OP,
    PREDICATE,
    RELATION,
    TARGET_FILTER,
    ZONE,
)

SPEC = CardSpec(
    definition=106225,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["FLYING"] | KEYWORD["TRAMPLE"],
    triggers=(
        TriggerSpec(
            208081,
            EVENT["SPELL_CAST"],
            "emrakul_cast_untap",
            source_zone=ZONE["stack"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
        TriggerSpec(
            208082,
            EVENT["BECOMES_TARGET"],
            "ward_sacrifice_three",
            relation=RELATION["OPPONENT"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
    activations=(
        ActivationSpec(
            208083,
            ZONE["hand"],
            "{3}",
            "emrakul_land_mana",
            target_filter=TARGET_FILTER["LAND"],
            source_move_to=ZONE["exile"],
        ),
    ),
    mana_abilities=(
        TapManaAbilitySpec(1471, color=5, amount=2, granting_ability=208083),
    ),
    programs=(
        EffectProgram(
            "emrakul_cast_untap",
            ((OP["UNTAP_CONTROLLER_TYPES"], CARD_TYPE["LAND"], 0), (OP["END"], 0, 0)),
        ),
        EffectProgram(
            "ward_sacrifice_three",
            ((OP["COUNTER_UNLESS_SACRIFICE"], 3, 0), (OP["END"], 0, 0)),
        ),
        EffectProgram(
            "emrakul_land_mana",
            ((OP["GRANT_LAND_MANA_UNTIL_EXILE_CAST"], 1471, 0), (OP["END"], 0, 0)),
        ),
    ),
)
