"""Exactly two ordered destruction groups share the ordinary spell frame."""

from mtgai.rules.card_specs import (
    CardSpec,
    EffectProgram,
    SpellModeSpec,
    SpellModesSpec,
)
from mtgai.rules.programs import at_least, at_most
from mtgai.rules.schema import CARD_KIND, CARD_TYPE, OP

SPEC = CardSpec(
    definition=106567,
    kind=CARD_KIND["SORCERY"],
    program="austere_artifacts",
    spell_modes=SpellModesSpec(
        87382,
        (
            SpellModeSpec(24392, "austere_artifacts"),
            SpellModeSpec(24393, "austere_enchantments"),
            SpellModeSpec(24394, "austere_small_creatures"),
            SpellModeSpec(24395, "austere_large_creatures"),
        ),
        minimum=2,
        maximum=2,
    ),
    programs=tuple(
        EffectProgram(
            name, ((OP["DESTROY_MATCHING_PERMANENTS"], types, bound), (OP["END"], 0, 0))
        )
        for name, types, bound in (
            ("austere_artifacts", CARD_TYPE["ARTIFACT"], 0),
            ("austere_enchantments", CARD_TYPE["ENCHANTMENT"], 0),
            ("austere_small_creatures", CARD_TYPE["CREATURE"], at_most(3)),
            ("austere_large_creatures", CARD_TYPE["CREATURE"], at_least(4)),
        )
    ),
)
