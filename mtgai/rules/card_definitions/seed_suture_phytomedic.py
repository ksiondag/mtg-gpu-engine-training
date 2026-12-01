"""Phytomedic's prepared inset reuses the existing Seed Suture program."""

from mtgai.rules.card_specs import CardSpec
from mtgai.rules.schema import CARD_KIND, TARGET_FILTER

SPEC = CardSpec(
    definition=106366,
    kind=CARD_KIND["SORCERY"],
    program="seed_suture_angel",
    prepared_only=True,
    target_filter=TARGET_FILTER["CREATURE"],
)
