"""Exact white Cat Soldier, with one source counter per life-gain occurrence."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram, TokenColorBasis
from mtgai.rules.schema import CARD_COLOR, CARD_KIND, EVENT, OP, RELATION, F

SPEC = CardSpec(
    definition=106552,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    token_color_basis=TokenColorBasis(
        106440,
        208302,
        CARD_COLOR["WHITE"],
        enters=False,
        intrinsic_ability=92970,
    ),
    programs=(
        EffectProgram(
            "pridemate_counter",
            ((OP["ADD_COUNTER"], F["counters"], 1), (OP["END"], 0, 0)),
        ),
    ),
    triggers=(
        TriggerSpec(
            92970,
            EVENT["LIFE_GAINED"],
            "pridemate_counter",
            relation=RELATION["CONTROLLER"],
        ),
    ),
)
