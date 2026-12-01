"""Three choose-one branches composed from ordinary shared effect services."""

from mtgai.rules.card_specs import (
    CardSpec,
    EffectProgram,
    SpellModeSpec,
    SpellModesSpec,
)
from mtgai.rules.schema import CARD_KIND, OP, TARGET_FILTER

SPEC = CardSpec(
    definition=106396,
    kind=CARD_KIND["INSTANT"],
    program="theorix_charm_counter",
    spell_modes=SpellModesSpec(
        208269,
        (
            SpellModeSpec(
                30062, "theorix_charm_counter", TARGET_FILTER["NONCREATURE_SPELL"]
            ),
            SpellModeSpec(27907, "theorix_charm_weaken", TARGET_FILTER["CREATURE"]),
            SpellModeSpec(208268, "theorix_charm_mill_draw"),
        ),
    ),
    programs=(
        EffectProgram(
            "theorix_charm_counter",
            ((OP["COUNTER_UNLESS_PAY_GENERIC"], 2, 0), (OP["END"], 0, 0)),
        ),
        EffectProgram(
            "theorix_charm_weaken", ((OP["MODIFY_TARGET"], -2, -2), (OP["END"], 0, 0))
        ),
        EffectProgram(
            "theorix_charm_mill_draw",
            (
                (OP["MILL_CONTROLLER"], 3, 0),
                (OP["DRAW_CONTROLLER"], 0, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
