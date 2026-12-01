"""Prowess and an opponent-damage-gated owner graveyard return with finality."""

from mtgai.rules.ability_specs import OpponentNoncombatDamageActivationSpec, TriggerSpec
from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, OP, RELATION, ZONE

SPEC = CardSpec(
    definition=106373,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    triggers=(
        TriggerSpec(
            137,
            EVENT["SPELL_CAST"],
            "cryotheory_prowess",
            creature=0,
            relation=RELATION["CONTROLLER"],
        ),
    ),
    activations=(
        ActivationSpec(
            208239,
            ZONE["graveyard"],
            "{B}{R}",
            "grim_return_finality",
            opponent_noncombat_damage=OpponentNoncombatDamageActivationSpec(),
        ),
    ),
    programs=(
        EffectProgram(
            "grim_return_finality",
            ((OP["RETURN_SOURCE_WITH_FINALITY"], 1, 0), (OP["END"], 0, 0)),
        ),
    ),
)
