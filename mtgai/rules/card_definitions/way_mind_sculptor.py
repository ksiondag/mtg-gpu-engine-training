"""Full Mind Sculptor: Empower and actual paid-loyalty event threshold."""

from mtgai.rules.ability_specs import LoyaltyCostRemovedSpec, TriggerSpec
from mtgai.rules.card_specs import CardSpec
from mtgai.rules.schema import CARD_KIND, EVENT, PREDICATE, RELATION, ZONE

SPEC = CardSpec(
    definition=106469,
    kind=CARD_KIND["ENCHANTMENT"],
    program="permanent_spell",
    triggers=(
        TriggerSpec(
            208320,
            EVENT["ZONE_CHANGED"],
            "empower_jace_five",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
        TriggerSpec(
            208345,
            EVENT["LOYALTY_ACTIVATED"],
            "draw_one_controller",
            relation=RELATION["CONTROLLER"],
            loyalty_cost_removed=LoyaltyCostRemovedSpec(2),
        ),
    ),
)
