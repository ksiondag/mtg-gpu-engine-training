"""Owner shuffle after an ordinary six-mana/self-sacrifice activation."""

from mtgai.rules.ability_specs import SelfSacrificeCostSpec
from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, OP, TARGET_FILTER, ZONE

SPEC = CardSpec(
    definition=106417,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    activations=(
        ActivationSpec(
            208289,
            ZONE["battlefield"],
            "{6}",
            "living_library_shuffle",
            target_filter=TARGET_FILTER["OPPONENT_CREATURE_OR_PLANESWALKER"],
            source_move_to=ZONE["graveyard"],
            self_sacrifice=SelfSacrificeCostSpec("creature"),
        ),
    ),
    programs=(
        EffectProgram(
            "living_library_shuffle",
            ((OP["SHUFFLE_TARGET_OWNER_LIBRARY"], 0, 0), (OP["END"], 0, 0)),
        ),
    ),
)
