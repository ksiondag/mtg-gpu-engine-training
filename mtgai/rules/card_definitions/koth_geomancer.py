"""Reach and all-origin land entry: damage, then current subject/Mountain LKI."""

from mtgai.rules.ability_specs import EventEntryTypesSpec, TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.programs import Label
from mtgai.rules.schema import CARD_KIND, CARD_TYPE, EVENT, KEYWORD, OP, RELATION, ZONE

SPEC = CardSpec(
    definition=106493,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["REACH"],
    programs=(
        EffectProgram(
            "koth_landfall",
            (
                (OP["DAMAGE_OPPONENT"], 1, 0),
                (OP["READ_ENTRY_SUBJECT_MOUNTAIN"], 0, 0),
                (OP["BRANCH"], "mountain", "done"),
                Label("mountain"),
                (OP["ADD_MANA"], 3, 1),
                Label("done"),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            208380,
            EVENT["ZONE_CHANGED"],
            "koth_landfall",
            to_zone=ZONE["battlefield"],
            relation=RELATION["CONTROLLER"],
            entry_types=EventEntryTypesSpec(CARD_TYPE["LAND"]),
        ),
    ),
)
