"""Prepared creature plus a shared current graveyard-card threshold."""

from mtgai.rules.ability_specs import StaticAbilitySpec, ZoneThresholdSpec
from mtgai.rules.card_specs import CardSpec, PreparationSpec
from mtgai.rules.schema import CARD_KIND, RELATION, STATIC_RULE, ZONE

SPEC = CardSpec(
    definition=106299,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    preparation=PreparationSpec(face=106300, enters_ability=204300),
    statics=(
        StaticAbilitySpec(
            ability=98080,
            rule=STATIC_RULE["SELF_CONTROLLER_ZONE_THRESHOLD"],
            relation=RELATION["CONTROLLER"],
            zone_threshold=ZoneThresholdSpec(ZONE["graveyard"], 7, 1, 1, 0),
        ),
    ),
)
