"""Way composes Empower with loyalty-triggered life and player permissions."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, OP, PREDICATE, RELATION, ZONE

SPEC = CardSpec(
    definition=106512,
    kind=CARD_KIND["ENCHANTMENT"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "empower_jace_five", ((OP["EMPOWER"], 106555, 5), (OP["END"], 0, 0))
        ),
        EffectProgram(
            "way_loyalty_benefit",
            (
                (OP["GAIN_CONTROLLER"], 1, 0),
                (OP["ADDITIONAL_LAND_PLAY"], 1, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            208320,
            EVENT["ZONE_CHANGED"],
            "empower_jace_five",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
        TriggerSpec(
            208403,
            EVENT["LOYALTY_ACTIVATED"],
            "way_loyalty_benefit",
            relation=RELATION["CONTROLLER"],
        ),
    ),
)
