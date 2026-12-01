"""Essence Burn composes ordinary damage and an exact-lifetime death replacement."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_COLOR, CARD_KIND, OP, TARGET_FILTER
from mtgai.rules.target_filters import with_required_colors

SPEC = CardSpec(
    definition=106312,
    kind=CARD_KIND["INSTANT"],
    program="essence_burn",
    target_filter=with_required_colors(
        TARGET_FILTER["CREATURE_OR_PLANESWALKER"],
        CARD_COLOR["BLACK"] | CARD_COLOR["GREEN"],
    ),
    programs=(
        EffectProgram(
            "essence_burn",
            (
                (OP["DAMAGE_TARGET"], 5, 0),
                (OP["GRANT_TARGET_DIES_EXILE_THIS_TURN"], 0, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
