"""Variable-X targeted uniform discard, composed from shared services."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, OP, TARGET_FILTER

SPEC = CardSpec(
    definition=106573,
    kind=CARD_KIND["SORCERY"],
    program="mind_twist",
    target_filter=TARGET_FILTER["PLAYER"],
    programs=(
        EffectProgram(
            "mind_twist",
            ((OP["RANDOM_DISCARD_TARGET_CHOSEN_X"], 0, 0), (OP["END"], 0, 0)),
        ),
    ),
)
