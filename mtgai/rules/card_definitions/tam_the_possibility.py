"""Full Tam printing composes typed costs, tap activation and proliferation."""

from mtgai.rules.ability_specs import StaticAbilitySpec
from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, CARD_TYPE, OP, RELATION, STATIC_RULE, ZONE

SPEC = CardSpec(
    definition=106521,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    statics=(
        StaticAbilitySpec(
            76992,
            STATIC_RULE["GENERIC_SPELL_COST"],
            generic_cost=-1,
            relation=RELATION["CONTROLLER"],
            spell_types=CARD_TYPE["PLANESWALKER"],
        ),
    ),
    activations=(
        ActivationSpec(
            208418, ZONE["battlefield"], "{W}{U}{B}{R}{G}", "tam_proliferate", tap=True
        ),
    ),
    programs=(
        EffectProgram(
            "tam_proliferate",
            (
                (OP["PROLIFERATE_CONTROLLED_PLANESWALKER_TYPES"], 0, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
