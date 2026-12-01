"""The exact Wordsmith inset106408, distinct from other Verse printings."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, OP, TARGET_FILTER

SPEC = CardSpec(
    definition=106408,
    kind=CARD_KIND["SORCERY"],
    program="wordsmith_vicious_verse",
    target_filter=TARGET_FILTER["OPPONENT_PLAYER"],
    prepared_only=True,
    programs=(
        EffectProgram(
            "wordsmith_vicious_verse",
            ((OP["DAMAGE_TARGET"], 1, 0), (OP["END"], 0, 0)),
        ),
    ),
)
