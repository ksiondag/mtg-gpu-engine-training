"""Dark Matter composes ordinary entry, shared milling and counted power."""

from mtgai.rules.ability_specs import StaticAbilitySpec, TriggerSpec, ZoneCountPowerSpec
from mtgai.rules.card_specs import CardSpec
from mtgai.rules.schema import CARD_KIND, EVENT, PREDICATE, RELATION, STATIC_RULE, ZONE

SPEC = CardSpec(
    definition=106281,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    triggers=(
        TriggerSpec(
            ability=101371,
            event=EVENT["ZONE_CHANGED"],
            program="mill_controller_three",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
    statics=(
        StaticAbilitySpec(
            ability=208143,
            rule=STATIC_RULE["SELF_CONTROLLER_ZONE_COUNT_POWER"],
            relation=RELATION["CONTROLLER"],
            zone_count_power=ZoneCountPowerSpec(zone=ZONE["graveyard"], per=7, power=2),
        ),
    ),
)
