"""Mill four, optional permanent among this resolution's results, then life."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, OP

SPEC = CardSpec(
    definition=106349,
    kind=CARD_KIND["INSTANT"],
    program="something_worth_saving",
    programs=(
        EffectProgram(
            "something_worth_saving",
            (
                (OP["MILL_CONTROLLER"], 4, 1),
                (OP["MAY_RETURN_MILLED_PERMANENT"], 0, 0),
                (OP["GAIN_CONTROLLER"], 1, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
