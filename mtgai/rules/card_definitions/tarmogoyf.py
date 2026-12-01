"""Printed all-zone characteristic definition composed with the ordinary creature."""

from mtgai.rules.ability_specs import GraveyardTypesPTSpec
from mtgai.rules.card_specs import CardSpec
from mtgai.rules.schema import CARD_KIND

SPEC = CardSpec(
    definition=106351,
    kind=CARD_KIND["CREATURE"],
    program="creature_spell",
    characteristic_pt=GraveyardTypesPTSpec(ability=91796),
)
