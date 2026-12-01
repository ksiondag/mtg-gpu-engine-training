"""Academic Ascent composes targeted temporary buffs and Jace empowerment."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, KEYWORD, OP, TARGET_FILTER

SPEC = CardSpec(
    definition=106226,
    kind=CARD_KIND["INSTANT"],
    program="academic_ascent",
    target_filter=TARGET_FILTER["CREATURE"],
    programs=(
        EffectProgram(
            "academic_ascent",
            (
                (OP["MODIFY_TARGET"], 2, 2),
                (OP["GRANT_TARGET_KEYWORDS"], KEYWORD["FLYING"], 0),
                (OP["EMPOWER"], 106555, 2),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
