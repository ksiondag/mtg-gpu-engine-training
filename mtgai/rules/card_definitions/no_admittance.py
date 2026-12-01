"""No Admittance composes a targeted damage packet and Jace empowerment."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, OP, TARGET_FILTER

SPEC = CardSpec(
    definition=106320,
    kind=CARD_KIND["SORCERY"],
    program="no_admittance",
    target_filter=TARGET_FILTER["ANY_TARGET"],
    programs=(
        EffectProgram(
            "no_admittance",
            (
                (OP["DAMAGE_TARGET"], 3, 0),
                (OP["EMPOWER"], 106555, 1),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
