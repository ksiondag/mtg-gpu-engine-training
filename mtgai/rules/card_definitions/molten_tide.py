"""Prepared instant creates an independent delayed triggered mana grant."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, OP

SPEC = CardSpec(
    definition=106324,
    kind=CARD_KIND["INSTANT"],
    program="molten_tide",
    prepared_only=True,
    programs=(
        EffectProgram(
            "molten_tide",
            (
                (OP["GRANT_MOUNTAIN_TAP_RED_MANA"], 208183, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
