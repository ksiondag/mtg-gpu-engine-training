"""Full Battalion: three Cadets, then Empower2; shared basic landcycling2."""

from mtgai.rules.card_specs import BasicLandcyclingSpec, CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, OP

SPEC = CardSpec(
    definition=106237,
    kind=CARD_KIND["SORCERY"],
    program="hexhaven_battalion",
    programs=(
        EffectProgram(
            "hexhaven_battalion",
            (
                (OP["CREATE_TOKENS"], 106551, 3),
                (OP["EMPOWER"], 106555, 2),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    basic_landcycling=(BasicLandcyclingSpec(170331, "{2}"),),
)
