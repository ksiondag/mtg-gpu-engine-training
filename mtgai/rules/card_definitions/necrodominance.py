"""A live player-rule suite and an independently resolving end-step life payment."""

from mtgai.rules.ability_specs import StaticAbilitySpec, TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, OP, RELATION, STATIC_RULE, STEP

SPEC = CardSpec(
    definition=106572,
    kind=CARD_KIND["ENCHANTMENT"],
    program="permanent_spell",
    statics=(
        StaticAbilitySpec(2004, STATIC_RULE["CONTROLLER_SKIP_DRAW_STEP"]),
        StaticAbilitySpec(
            172293, STATIC_RULE["CONTROLLER_MAX_HAND_SIZE"], maximum_hand_size=5
        ),
        StaticAbilitySpec(172294, STATIC_RULE["CONTROLLER_GRAVEYARD_EXILE"]),
    ),
    triggers=(
        TriggerSpec(
            172292,
            EVENT["PHASE_BEGAN"],
            "necrodominance_payment",
            turn_step=STEP["END"],
            relation=RELATION["CONTROLLER"],
        ),
    ),
    programs=(
        EffectProgram(
            "necrodominance_payment",
            (
                (OP["PAY_CONTROLLER_LIFE"], 0, 0),
                (OP["DRAW_CONTROLLER_VALUE"], 0, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
