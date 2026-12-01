"""Temporary subtype-scoped loyalty timing followed by ordinary Empower."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, OP, SUBTYPE

SPEC = CardSpec(
    definition=106258,
    kind=CARD_KIND["INSTANT"],
    program="jaces_machinations",
    programs=(
        EffectProgram(
            "jaces_machinations",
            (
                (OP["GRANT_LOYALTY_INSTANT"], SUBTYPE["JACE"], 0),
                (OP["EMPOWER"], 106555, 8),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
