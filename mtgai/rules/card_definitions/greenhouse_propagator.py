"""Greenhouse composes another-creature entry, life gain and a tap-mana ability."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram, TapManaAbilitySpec
from mtgai.rules.mana_cost import SYMBOLS
from mtgai.rules.schema import CARD_KIND, EVENT, OP, PREDICATE, RELATION, ZONE

SPEC = CardSpec(
    definition=106338,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "greenhouse_entry_life",
            (
                (OP["GAIN_CONTROLLER"], 1, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            ability=122104,
            event=EVENT["ZONE_CHANGED"],
            program="greenhouse_entry_life",
            to_zone=ZONE["battlefield"],
            creature=1,
            relation=RELATION["CONTROLLER"],
            predicate=PREDICATE["OTHER_SUBJECT"],
        ),
    ),
    mana_abilities=(TapManaAbilitySpec(ability=1005, color=SYMBOLS["G"]),),
)
