"""Futurescribe composes permanent entry, flying and a history-conditioned trigger."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec
from mtgai.rules.schema import CARD_KIND, EVENT, KEYWORD, RELATION, STEP, TARGET_FILTER

SPEC = CardSpec(
    definition=106364,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["FLYING"],
    triggers=(
        TriggerSpec(
            208231,
            EVENT["PHASE_BEGAN"],
            "boost_or_counter_after_look",
            turn_step=STEP["BEGIN_COMBAT"],
            relation=RELATION["CONTROLLER"],
            target_filter=TARGET_FILTER["OTHER_FRIENDLY_CREATURE"],
        ),
    ),
)
