"""Return all own graveyard nonland permanent cards in one shared entry group."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, OP

SPEC = CardSpec(
    definition=106245,
    kind=CARD_KIND["SORCERY"],
    program="return_to_the_light_realms",
    programs=(
        EffectProgram(
            "return_to_the_light_realms",
            ((OP["RETURN_GRAVEYARD_NONLAND_PERMANENTS"], 0, 0), (OP["END"], 0, 0)),
        ),
    ),
)
