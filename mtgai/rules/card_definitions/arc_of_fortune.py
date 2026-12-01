"""APNAP options, simultaneous selected hands, then seven individual draws."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, OP

SPEC = CardSpec(
    definition=106275,
    kind=CARD_KIND["SORCERY"],
    program="arc_of_fortune",
    prepared_only=True,
    programs=(
        EffectProgram(
            "arc_of_fortune",
            (
                (OP["MAY_PLAYER_APNAP"], 0, 0),
                (OP["MAY_PLAYER_APNAP"], 1, 0),
                (OP["DISCARD_CHOSEN_HANDS"], 0, 0),
                *(
                    (OP["DRAW_CHOSEN_PLAYER_APNAP"], order, 0)
                    for order in range(2)
                    for _ in range(7)
                ),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
