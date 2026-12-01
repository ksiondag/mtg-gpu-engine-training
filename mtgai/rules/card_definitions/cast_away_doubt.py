"""Cast Away Doubt composes two ordinary draws and one simultaneous packet group."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, OP

SPEC = CardSpec(
    definition=106280,
    kind=CARD_KIND["SORCERY"],
    program="cast_away_doubt",
    programs=(
        EffectProgram(
            "cast_away_doubt",
            (
                (OP["DRAW_CONTROLLER"], 0, 0),
                (OP["DRAW_CONTROLLER"], 0, 0),
                (OP["DAMAGE_EACH_PLAYER"], 2, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
