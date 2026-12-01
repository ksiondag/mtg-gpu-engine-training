"""Pegasus composes Flying and a paid repeatable controller-creature modifier."""

from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, KEYWORD, OP, ZONE

SPEC = CardSpec(
    definition=106246,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["FLYING"],
    programs=(
        EffectProgram(
            "pegasus_team",
            (
                (OP["MODIFY_CONTROLLER_CREATURES"], 1, 1),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    activations=(
        ActivationSpec(
            ability=21730,
            source_zone=ZONE["battlefield"],
            cost="{4}{W}",
            program="pegasus_team",
        ),
    ),
)
