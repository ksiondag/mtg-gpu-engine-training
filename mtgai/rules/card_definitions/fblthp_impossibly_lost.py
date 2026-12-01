"""Fblthp composes occurrence matching, draws, win and owner shuffle."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.programs import Label
from mtgai.rules.schema import CARD_KIND, EVENT, OP, PREDICATE

SPEC = CardSpec(
    definition=106458,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    triggers=(
        TriggerSpec(
            208332,
            EVENT["COMBAT_DAMAGE_PLAYER"],
            "fblthp_combat",
            predicate=PREDICATE["OPPONENT_COMBAT_DURING_CONTROLLER_TURN"],
        ),
    ),
    programs=(
        EffectProgram(
            "fblthp_combat",
            (
                (OP["DRAW_CONTROLLER"], 0, 0),
                (OP["DRAW_CONTROLLER"], 0, 0),
                (OP["READ_CONTROLLER_LIBRARY_EMPTY"], 0, 0),
                (OP["BRANCH"], "win", "shuffle"),
                Label("win"),
                (OP["WIN_CONTROLLER"], 0, 0),
                Label("shuffle"),
                (OP["SHUFFLE_SOURCE_OWNER_LIBRARY"], 0, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
