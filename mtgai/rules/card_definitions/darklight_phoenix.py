"""Darklight Phoenix composes ordinary entry, keywords and a graveyard listener."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec
from mtgai.rules.schema import (
    CARD_KIND,
    CONDITION,
    EVENT,
    KEYWORD,
    RELATION,
    STEP,
    ZONE,
)

SPEC = CardSpec(
    definition=106282,
    kind=CARD_KIND["CREATURE"],
    program="creature_spell",
    keywords=KEYWORD["FLYING"] | KEYWORD["HASTE"],
    triggers=(
        TriggerSpec(
            ability=208144,
            event=EVENT["PHASE_BEGAN"],
            program="return_source",
            turn_step=STEP["BEGIN_COMBAT"],
            relation=RELATION["CONTROLLER"],
            source_zone=ZONE["graveyard"],
            condition=CONDITION["DEATHS_AT_LEAST"],
            condition_min=2,
        ),
    ),
)
