"""Eardrum Rattler composes current-power targeting and a turn blocking restriction."""

from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, OP, TARGET_FILTER, ZONE
from mtgai.rules.target_filters import with_maximum_power

SPEC = CardSpec(
    definition=106311,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    activations=(
        ActivationSpec(
            ability=208173,
            source_zone=ZONE["battlefield"],
            cost="{1}",
            program="rattler_unblockable",
            tap=True,
            target_filter=with_maximum_power(
                TARGET_FILTER["OTHER_CONTROLLED_CREATURE"], 2
            ),
        ),
    ),
    programs=(
        EffectProgram(
            "rattler_unblockable",
            ((OP["TARGET_CANT_BE_BLOCKED"], 0, 0), (OP["END"], 0, 0)),
        ),
    ),
)
