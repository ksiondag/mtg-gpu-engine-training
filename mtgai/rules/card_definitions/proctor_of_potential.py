"""Controlled entries surveil; a history-gated grave activation returns with finality."""

from mtgai.rules.ability_specs import CompletedLookActivationSpec, TriggerSpec
from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, OP, RELATION, ZONE

SPEC = CardSpec(
    definition=106384,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    triggers=(
        TriggerSpec(
            208252,
            EVENT["ZONE_CHANGED"],
            "surveil_one",
            to_zone=ZONE["battlefield"],
            creature=1,
            relation=RELATION["CONTROLLER"],
        ),
    ),
    activations=(
        ActivationSpec(
            208253,
            ZONE["graveyard"],
            "{W}{U}",
            "proctor_return_finality",
            completed_look=CompletedLookActivationSpec(),
        ),
    ),
    programs=(
        EffectProgram(
            "proctor_return_finality",
            (
                (OP["RETURN_SOURCE_WITH_FINALITY"], 1, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
