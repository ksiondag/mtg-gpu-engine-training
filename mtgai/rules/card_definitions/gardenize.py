"""Gardenize composes ordinary enchantment entry and shared counter/mana effects."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec
from mtgai.rules.schema import CARD_KIND, EVENT, RELATION, STEP, ZONE

SPEC = CardSpec(
    definition=106337,
    kind=CARD_KIND["ENCHANTMENT"],
    program="permanent_spell",
    triggers=(
        TriggerSpec(
            208196,
            EVENT["ZONE_CHANGED"],
            "gardenize_charge",
            from_zone=ZONE["battlefield"],
            to_zone=ZONE["graveyard"],
            creature=1,
            relation=RELATION["CONTROLLER"],
        ),
        TriggerSpec(
            208197,
            EVENT["PHASE_BEGAN"],
            "gardenize_mana",
            turn_step=STEP["FIRST_MAIN"],
            relation=RELATION["CONTROLLER"],
        ),
    ),
)
