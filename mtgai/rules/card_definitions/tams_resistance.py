"""Tam's optional creature counter/vigilance precedes ordinary Jace Empower."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, KEYWORD, OP, TARGET_FILTER, TARGET_FLAG, F

SPEC = CardSpec(
    definition=106394,
    kind=CARD_KIND["SORCERY"],
    program="tams_resistance",
    target_filter=TARGET_FILTER["CREATURE"] | TARGET_FLAG["OPTIONAL"],
    programs=(
        EffectProgram(
            "tams_resistance",
            (
                (OP["ADD_TARGET_COUNTER"], F["counters"], 1),
                (OP["GRANT_TARGET_KEYWORDS"], KEYWORD["VIGILANCE"], 0),
                (OP["EMPOWER"], 106555, 4),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
