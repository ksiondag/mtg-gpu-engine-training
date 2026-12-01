"""Recruitment retains its exact created cohort through token-entry matching."""

from mtgai.rules.card_specs import CardSpec, EffectProgram, FlashbackSpec
from mtgai.rules.programs import Label
from mtgai.rules.schema import CARD_KIND, OP, ZONE

SPEC = CardSpec(
    definition=106387,
    kind=CARD_KIND["SORCERY"],
    program="recursive_recruitment",
    flashback=FlashbackSpec(208256, "{6}{U}{B}"),
    programs=(
        EffectProgram(
            "recursive_recruitment",
            (
                (OP["CREATE_TOKEN_COHORT"], 106551, 2),
                (OP["READ_CAST_ORIGIN"], ZONE["graveyard"], 0),
                (OP["BRANCH"], "counters", "end"),
                Label("counters"),
                (OP["ADD_CREATED_TOKEN_ZONE_COUNTERS"], ZONE["graveyard"], 3),
                Label("end"),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
