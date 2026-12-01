"""Exact nonbasic Forest land-creature token; ordinary creature tap readiness."""

from mtgai.rules.card_specs import CardSpec, TapManaAbilitySpec
from mtgai.rules.mana_cost import SYMBOLS
from mtgai.rules.schema import CARD_KIND

SPEC = CardSpec(
    definition=106559,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    mana_abilities=(TapManaAbilitySpec(1005, color=SYMBOLS["G"]),),
)
