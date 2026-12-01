"""Two independent target roles; selected permanent deals one-way damage."""

from mtgai.rules.ability_specs import TargetRolesSpec
from mtgai.rules.card_specs import (
    CardSpec,
    EffectProgram,
    SpellModeSpec,
    SpellModesSpec,
)
from mtgai.rules.schema import CARD_KIND, OP, TARGET_FILTER

SPEC = CardSpec(
    definition=106335,
    kind=CARD_KIND["INSTANT"],
    program="compel_creature_damage",
    spell_modes=SpellModesSpec(
        210009,
        (
            SpellModeSpec(
                208192,
                "compel_creature_damage",
                target_roles=TargetRolesSpec(
                    TARGET_FILTER["FRIENDLY_CREATURE"],
                    TARGET_FILTER["OPPONENT_CREATURE_OR_PLANESWALKER"],
                ),
            ),
            SpellModeSpec(
                210008,
                "compel_planeswalker_damage",
                target_roles=TargetRolesSpec(
                    TARGET_FILTER["FRIENDLY_PLANESWALKER"],
                    TARGET_FILTER["OPPONENT_CREATURE_OR_PLANESWALKER"],
                ),
            ),
        ),
    ),
    programs=tuple(
        EffectProgram(
            name, ((OP["SELECTED_PERMANENT_DAMAGE"], loyalty, 0), (OP["END"], 0, 0))
        )
        for name, loyalty in [
            ("compel_creature_damage", 0),
            ("compel_planeswalker_damage", 1),
        ]
    ),
)
