"""Way composes Empower and controlled-death loyalty counter placement."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, OP, PREDICATE, RELATION, ZONE, F

SPEC = CardSpec(
    definition=106484,
    kind=CARD_KIND["ENCHANTMENT"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "controller_planeswalker_loyalty",
            (
                (OP["ADD_CONTROLLER_PLANESWALKER_COUNTERS"], F["loyalty"], 1),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            208187,
            EVENT["ZONE_CHANGED"],
            "empower_jace_two",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
        TriggerSpec(
            208369,
            EVENT["ZONE_CHANGED"],
            "controller_planeswalker_loyalty",
            from_zone=ZONE["battlefield"],
            to_zone=ZONE["graveyard"],
            creature=1,
            relation=RELATION["CONTROLLER"],
        ),
    ),
)
