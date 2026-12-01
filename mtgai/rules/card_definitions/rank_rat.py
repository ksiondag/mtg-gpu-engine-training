"""ETB composition reuses the shared mandatory opponent-discard service."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, OP, PREDICATE, ZONE

SPEC = CardSpec(
    definition=106290,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    triggers=(
        TriggerSpec(
            ability=176473,
            event=EVENT["ZONE_CHANGED"],
            program="opponent_discards_one",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
    programs=(
        EffectProgram(
            "opponent_discards_one",
            ((OP["DISCARD_OPPONENT"], 0, 0), (OP["END"], 0, 0)),
        ),
    ),
)
