"""Prior-value exile receipt, ordinary tapped entry and lifetime-bound delayed exile."""

from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.programs import ProgramRef
from mtgai.rules.schema import CARD_KIND, OP, TARGET_FILTER

SPEC = CardSpec(
    definition=106405,
    kind=CARD_KIND["INSTANT"],
    program="vindictive_triumph",
    target_filter=TARGET_FILTER["CREATURE_OR_PLANESWALKER"],
    programs=(
        EffectProgram(
            "vindictive_triumph",
            (
                (OP["EXILE_TARGET_CARD_RECEIPT"], 4, 0),
                (
                    OP["RETURN_MOVED_CARD_TAPPED_NEXT_END"],
                    ProgramRef("triumph_delayed_exile"),
                    208431,
                ),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "triumph_delayed_exile",
            (
                # Historical opcode name; shared service accepts any permanent.
                (OP["EXILE_DELAYED_TOKEN"], 0, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
