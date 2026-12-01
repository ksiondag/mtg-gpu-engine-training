"""The prepared inset composes a targeted counter and controller life gain."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, OP, TARGET_FILTER, F

SPEC = CardSpec(
    definition=106228,
    kind=CARD_KIND["SORCERY"],
    program="seed_suture_angel",
    prepared_only=True,
    target_filter=TARGET_FILTER["CREATURE"],
    programs=(
        EffectProgram(
            "seed_suture_angel",
            (
                (OP["ADD_TARGET_COUNTER"], F["counters"], 1),
                (OP["GAIN_CONTROLLER"], 1, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
