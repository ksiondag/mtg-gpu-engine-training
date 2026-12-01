"""Identity Echo composes exile, public reveal, ordinary entry and random bottom."""

from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, OP, TARGET_FILTER, ZONE

SPEC = CardSpec(
    definition=106318,
    kind=CARD_KIND["ENCHANTMENT"],
    program="permanent_spell",
    activations=(
        ActivationSpec(
            208181,
            ZONE["battlefield"],
            "{3}{R}",
            "identity_echo",
            target_filter=TARGET_FILTER["CONTROLLED_CREATURE_OR_PLANESWALKER"],
            sorcery_only=True,
        ),
    ),
    programs=(
        EffectProgram(
            "identity_echo",
            (
                (OP["MOVE_TARGET"], ZONE["battlefield"], ZONE["exile"]),
                (OP["REVEAL_UNTIL_PERMANENT_RANDOM_BOTTOM"], 0, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
