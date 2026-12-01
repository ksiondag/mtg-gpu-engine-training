"""Proft composes cast admission, menace and a targeted hand-discard activation."""

from mtgai.rules.card_specs import (
    ActivationSpec,
    CardSpec,
    EffectProgram,
    GraveyardCastPermissionSpec,
)
from mtgai.rules.schema import CARD_KIND, KEYWORD, OP, TARGET_FILTER, ZONE

SPEC = CardSpec(
    definition=106480,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["MENACE"],
    graveyard_cast_permission=GraveyardCastPermissionSpec(208363, 7),
    activations=(
        ActivationSpec(
            ability=208364,
            source_zone=ZONE["hand"],
            cost="{B}",
            source_move_to=ZONE["graveyard"],
            program="proft_weaken",
            target_filter=TARGET_FILTER["CREATURE"],
        ),
    ),
    programs=(
        EffectProgram(
            "proft_weaken",
            ((OP["MODIFY_TARGET"], -3, -1), (OP["END"], 0, 0)),
        ),
    ),
)
