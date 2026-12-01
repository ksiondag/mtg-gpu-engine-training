"""Bounded own-graveyard entry followed by the shared Jace empower service."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, OP, TARGET_FILTER, ZONE
from mtgai.rules.target_filters import with_maximum_mana_value

MAXIMUM_RETURN_MANA_VALUE = 6

SPEC = CardSpec(
    definition=106291,
    kind=CARD_KIND["SORCERY"],
    target_filter=with_maximum_mana_value(
        TARGET_FILTER["OWN_GRAVEYARD_CREATURE_OR_PLANESWALKER_CARD"],
        MAXIMUM_RETURN_MANA_VALUE,
    ),
    program="rewrite_return_empower",
    programs=(
        EffectProgram(
            "rewrite_return_empower",
            (
                (OP["MOVE_TARGET"], ZONE["graveyard"], ZONE["battlefield"]),
                (OP["EMPOWER"], 106555, 2),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
