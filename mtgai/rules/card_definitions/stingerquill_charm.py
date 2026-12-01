"""Stingerquill Charm's three independent modal programs."""

from mtgai.rules.card_specs import (
    CardSpec,
    EffectProgram,
    SpellModeSpec,
    SpellModesSpec,
)
from mtgai.rules.schema import CARD_KIND, KEYWORD, OP, TARGET_FILTER

SPEC = CardSpec(
    definition=106390,
    kind=CARD_KIND["INSTANT"],
    program="stingerquill_damage",
    spell_modes=SpellModesSpec(
        208262,
        (
            SpellModeSpec(70361, "stingerquill_damage", TARGET_FILTER["ANY_TARGET"]),
            SpellModeSpec(208260, "stingerquill_keywords", TARGET_FILTER["CREATURE"]),
            SpellModeSpec(208261, "stingerquill_cadet"),
        ),
    ),
    programs=(
        EffectProgram(
            "stingerquill_damage", ((OP["DAMAGE_TARGET"], 3, 0), (OP["END"], 0, 0))
        ),
        EffectProgram(
            "stingerquill_keywords",
            (
                (
                    OP["GRANT_TARGET_KEYWORDS"],
                    KEYWORD["FIRST_STRIKE"] | KEYWORD["DEATHTOUCH"],
                    0,
                ),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "stingerquill_cadet",
            (
                (OP["CREATE_TOKEN_KEYWORDS_EOT"], 106551, KEYWORD["HASTE"]),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
