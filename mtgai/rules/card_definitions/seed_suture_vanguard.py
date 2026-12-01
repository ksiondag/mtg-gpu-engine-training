"""Vanguard's prepared inset reuses the shared Seed Suture effect program."""

from mtgai.rules.card_specs import CardSpec
from mtgai.rules.schema import CARD_KIND, TARGET_FILTER

SPEC = CardSpec(
    definition=106404,
    kind=CARD_KIND["SORCERY"],
    program="seed_suture_angel",
    prepared_only=True,
    target_filter=TARGET_FILTER["CREATURE"],
)
