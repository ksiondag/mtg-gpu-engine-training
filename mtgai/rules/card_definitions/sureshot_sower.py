"""Sower composes reach, a self-discard activation cost and flying destruction."""

from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import (
    CARD_KIND,
    KEYWORD,
    OP,
    TARGET_FILTER,
    TARGET_INFORMATION,
    ZONE,
)

SPEC = CardSpec(
    definition=106350,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["REACH"],
    activations=(
        ActivationSpec(
            ability=208212,
            source_zone=ZONE["hand"],
            cost="{3}{G}",
            source_move_to=ZONE["graveyard"],
            program="sower_destroy_flyer",
            target_filter=TARGET_FILTER["CREATURE_WITH_FLYING"],
        ),
    ),
    programs=(
        EffectProgram(
            "sower_destroy_flyer",
            (
                (OP["DESTROY_TARGET"], TARGET_INFORMATION["CURRENT"], 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
