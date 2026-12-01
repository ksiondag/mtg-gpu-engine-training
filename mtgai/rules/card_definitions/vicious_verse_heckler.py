"""Exact Heckler inset reuses the existing one-damage hybrid Verse program."""

from mtgai.rules.card_specs import CardSpec
from mtgai.rules.schema import CARD_KIND, TARGET_FILTER

SPEC = CardSpec(
    definition=106316,
    kind=CARD_KIND["SORCERY"],
    program="voxmancer_vicious_verse",
    target_filter=TARGET_FILTER["OPPONENT_PLAYER"],
    prepared_only=True,
)
