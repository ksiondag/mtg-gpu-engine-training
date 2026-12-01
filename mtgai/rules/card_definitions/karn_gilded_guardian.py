"""Exact five independent two-brid choices and current other-artifact colors."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, CARD_TYPE, EVENT, KEYWORD, OP, PREDICATE, ZONE

SPEC = CardSpec(
    definition=106517,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["VIGILANCE"] | KEYWORD["TRAMPLE"],
    programs=(
        EffectProgram(
            "gilded_guardian_entry",
            (
                (OP["READ_CONTROLLED_OTHER_TYPES_COLORS"], CARD_TYPE["ARTIFACT"], 0),
                (OP["DRAW_CONTROLLER_VALUE"], 0, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            ability=208412,
            event=EVENT["ZONE_CHANGED"],
            program="gilded_guardian_entry",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
)
