"""Choose a controller-team boost or one creature's boost, first strike and counter."""

from mtgai.rules.card_specs import (
    CardSpec,
    EffectProgram,
    SpellModeSpec,
    SpellModesSpec,
)
from mtgai.rules.schema import CARD_KIND, KEYWORD, OP, TARGET_FILTER, F

SPEC = CardSpec(
    definition=106360,
    kind=CARD_KIND["INSTANT"],
    program="sanctum_team",
    spell_modes=SpellModesSpec(
        208225,
        (
            SpellModeSpec(23611, "sanctum_team"),
            SpellModeSpec(208224, "sanctum_target", TARGET_FILTER["CREATURE"]),
        ),
    ),
    programs=(
        EffectProgram(
            "sanctum_team",
            ((OP["MODIFY_CONTROLLER_CREATURES"], 2, 0), (OP["END"], 0, 0)),
        ),
        EffectProgram(
            "sanctum_target",
            (
                (OP["MODIFY_TARGET"], 2, 0),
                (OP["GRANT_TARGET_KEYWORDS"], KEYWORD["FIRST_STRIKE"], 0),
                (OP["ADD_TARGET_COUNTER"], F["counters"], 1),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
