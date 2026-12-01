"""Tomik composes flying, a granted attack limit and a tap-to-fly activation."""

from mtgai.rules.ability_specs import StaticAbilitySpec
from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, KEYWORD, OP, STATIC_RULE, TARGET_FILTER, ZONE

SPEC = CardSpec(
    definition=106451,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["FLYING"],
    programs=(
        EffectProgram(
            "tomik_grant_flying",
            (
                (OP["GRANT_TARGET_KEYWORDS"], KEYWORD["FLYING"], 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    activations=(
        ActivationSpec(
            ability=208319,
            source_zone=ZONE["battlefield"],
            cost="",
            tap=True,
            program="tomik_grant_flying",
            target_filter=TARGET_FILTER["CREATURE_WITH_PLUS_COUNTER"],
        ),
    ),
    statics=(
        StaticAbilitySpec(
            ability=208318,
            rule=STATIC_RULE["CONTROLLED_PLANESWALKER_ATTACK_LIMIT"],
            planeswalker_attack_limit=1,
        ),
    ),
)
