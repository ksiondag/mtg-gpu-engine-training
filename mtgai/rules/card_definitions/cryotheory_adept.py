"""Prowess and a sorcery-speed graveyard activation compose shared rules."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, OP, RELATION, TARGET_FILTER, ZONE, F

SPEC = CardSpec(
    definition=106252,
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
    programs=(
        EffectProgram(
            "cryotheory_prowess",
            ((OP["MODIFY_SOURCE"], 1, 1), (OP["END"], 0, 0)),
        ),
        EffectProgram(
            "cryotheory_stun",
            (
                (OP["UNTAP_TARGET"], 0, 1),
                (OP["ADD_TARGET_COUNTER"], F["stun_counters"], 1),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    activations=(
        ActivationSpec(
            208109,
            ZONE["graveyard"],
            "{3}{U}",
            "cryotheory_stun",
            target_filter=TARGET_FILTER["CREATURE"],
            source_move_to=ZONE["exile"],
            sorcery_only=True,
        ),
    ),
)
