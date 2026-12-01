"""A three-mode instant: flying damage, permanent counters/temporary trample, or mana."""

from mtgai.rules.card_specs import (
    CardSpec,
    EffectProgram,
    SpellModeSpec,
    SpellModesSpec,
)
from mtgai.rules.schema import CARD_KIND, KEYWORD, OP, TARGET_FILTER, F

SPEC = CardSpec(
    definition=106375,
    kind=CARD_KIND["INSTANT"],
    program="konstrari_flying_damage",
    spell_modes=SpellModesSpec(
        208244,
        (
            SpellModeSpec(
                121953, "konstrari_flying_damage", TARGET_FILTER["CREATURE_WITH_FLYING"]
            ),
            SpellModeSpec(
                208242, "konstrari_counters_trample", TARGET_FILTER["CREATURE"]
            ),
            SpellModeSpec(208243, "konstrari_colorless"),
        ),
    ),
    programs=(
        EffectProgram(
            "konstrari_flying_damage", ((OP["DAMAGE_TARGET"], 6, 0), (OP["END"], 0, 0))
        ),
        EffectProgram(
            "konstrari_counters_trample",
            (
                (OP["ADD_TARGET_COUNTER"], F["counters"], 2),
                (OP["GRANT_TARGET_KEYWORDS"], KEYWORD["TRAMPLE"], 0),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "konstrari_colorless", ((OP["ADD_MANA"], 5, 3), (OP["END"], 0, 0))
        ),
    ),
)
