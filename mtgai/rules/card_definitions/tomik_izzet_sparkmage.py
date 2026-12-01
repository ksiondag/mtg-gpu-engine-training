"""Tomik composes prowess and a source-controller qualified damage replacement."""

from mtgai.rules.ability_specs import StaticAbilitySpec, TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, OP, RELATION, STATIC_RULE

SPEC = CardSpec(
    definition=106498,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    statics=(
        StaticAbilitySpec(
            ability=208384,
            rule=STATIC_RULE["CONTROLLER_NONCOMBAT_OPPONENT_DAMAGE_BONUS"],
            damage_bonus=1,
        ),
    ),
    triggers=(
        TriggerSpec(
            137,
            EVENT["SPELL_CAST"],
            "tomik_izzet_prowess",
            creature=0,
            relation=RELATION["CONTROLLER"],
        ),
    ),
    programs=(
        EffectProgram(
            "tomik_izzet_prowess",
            (
                (OP["MODIFY_SOURCE"], 1, 1),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
