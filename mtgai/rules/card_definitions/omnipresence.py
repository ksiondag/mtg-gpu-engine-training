"""Omnipresence: optional hand casting with a live creature-count ceiling."""

from mtgai.rules.ability_specs import StaticAbilitySpec
from mtgai.rules.card_specs import CardSpec
from mtgai.rules.schema import CARD_KIND, STATIC_RULE

SPEC = CardSpec(
    definition=106345,
    kind=CARD_KIND["ENCHANTMENT"],
    program="permanent_spell",
    statics=(StaticAbilitySpec(208207, STATIC_RULE["HAND_FREE_BASE_CREATURE_COUNT"]),),
)
