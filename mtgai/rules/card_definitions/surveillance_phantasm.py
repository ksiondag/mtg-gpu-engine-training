"""Surveillance Phantasm composes printed keywords, look permission and surveil."""

from mtgai.rules.ability_specs import StaticAbilitySpec
from mtgai.rules.card_specs import ActivationSpec, CardSpec
from mtgai.rules.schema import CARD_KIND, KEYWORD, STATIC_RULE, ZONE

SPEC = CardSpec(
    definition=106269,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["DEFENDER"] | KEYWORD["FLYING"] | KEYWORD["VIGILANCE"],
    activations=(
        ActivationSpec(
            ability=208132,
            source_zone=ZONE["battlefield"],
            cost="{3}{U}",
            program="surveil_one",
        ),
    ),
    statics=(
        StaticAbilitySpec(
            ability=208131,
            rule=STATIC_RULE["SELF_ATTACK_WITH_DEFENDER_AFTER_LOOK"],
        ),
    ),
)
