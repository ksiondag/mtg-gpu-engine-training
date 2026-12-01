"""Another graveyard creature target precedes ordinary mana/self-exile costs."""

from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, OP, TARGET_FILTER, ZONE

SPEC = CardSpec(
    definition=106298,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    activations=(
        ActivationSpec(
            173944,
            ZONE["graveyard"],
            "{3}{B}",
            "necromancer_return_other_creature",
            target_filter=TARGET_FILTER["OWN_GRAVEYARD_OTHER_CREATURE_CARD"],
            source_move_to=ZONE["exile"],
        ),
    ),
    programs=(
        EffectProgram(
            "necromancer_return_other_creature",
            ((OP["MOVE_TARGET"], ZONE["graveyard"], ZONE["hand"]), (OP["END"], 0, 0)),
        ),
    ),
)
