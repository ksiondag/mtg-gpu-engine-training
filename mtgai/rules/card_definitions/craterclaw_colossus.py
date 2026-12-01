"""Current controlled artifact count feeds one fixed-set temporary modifier."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, CARD_TYPE, EVENT, KEYWORD, OP, PREDICATE, ZONE

SPEC = CardSpec(
    definition=106308,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["HASTE"],
    programs=(
        EffectProgram(
            "craterclaw_team",
            (
                (OP["COUNT_CONTROLLER_TYPE"], CARD_TYPE["ARTIFACT"], 0),
                (OP["MODIFY_CONTROLLER_CREATURES_VALUE"], 0, KEYWORD["TRAMPLE"]),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            208170,
            EVENT["ZONE_CHANGED"],
            "craterclaw_team",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
)
