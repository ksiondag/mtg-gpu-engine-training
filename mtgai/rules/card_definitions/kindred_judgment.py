"""Choose a current creature type, then apply one simultaneous destruction."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, OP

SPEC = CardSpec(
    definition=106238,
    kind=CARD_KIND["SORCERY"],
    program="kindred_judgment",
    programs=(
        EffectProgram(
            "kindred_judgment",
            (
                (OP["CHOOSE_CREATURE_TYPE"], 0, 0),
                (OP["DESTROY_EXCEPT_CHOSEN_CREATURE_TYPE"], 0, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
