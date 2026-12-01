"""Full Germinate printing, reading actual gained life when the spell resolves."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EFFECT_AMOUNT, OP

SPEC = CardSpec(
    definition=106234,
    kind=CARD_KIND["INSTANT"],
    program="germinate_recruits",
    programs=(
        EffectProgram(
            "germinate_recruits",
            (
                (
                    OP["CREATE_TOKENS_DYNAMIC"],
                    106551,
                    EFFECT_AMOUNT["LIFE_GAINED_THIS_TURN"],
                ),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
