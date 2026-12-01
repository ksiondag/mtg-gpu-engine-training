"""Two exclusive Icy modes share targeting, unless-payment and layer-7c services."""

from mtgai.rules.card_specs import (
    CardSpec,
    EffectProgram,
    SpellModeSpec,
    SpellModesSpec,
)
from mtgai.rules.schema import CARD_KIND, OP, TARGET_FILTER

SPEC = CardSpec(
    definition=106256,
    kind=CARD_KIND["INSTANT"],
    program="icy_counter",
    spell_modes=SpellModesSpec(
        208114,
        (
            SpellModeSpec(
                208113, "icy_counter", TARGET_FILTER["CREATURE_OR_LEGENDARY_SPELL"]
            ),
            SpellModeSpec(2125, "icy_weaken", TARGET_FILTER["CREATURE"]),
        ),
    ),
    programs=(
        EffectProgram(
            "icy_counter", ((OP["COUNTER_UNLESS_PAY_GENERIC"], 3, 0), (OP["END"], 0, 0))
        ),
        EffectProgram("icy_weaken", ((OP["MODIFY_TARGET"], -5, 0), (OP["END"], 0, 0))),
    ),
)
