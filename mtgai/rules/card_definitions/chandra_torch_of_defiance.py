"""Four printed loyalty abilities compose resolution casting and emblem services."""

from mtgai.rules.card_specs import CardSpec, EffectProgram, LoyaltyAbilitySpec
from mtgai.rules.programs import Label, ProgramRef
from mtgai.rules.schema import CARD_KIND, OP, TARGET_FILTER

SPEC = CardSpec(
    definition=106489,
    kind=CARD_KIND["PLANESWALKER"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "torch_exile_cast",
            (
                (OP["EXILE_TOP_OPTIONAL_CAST"], 0, 0),
                (OP["BRANCH"], "done", "damage"),
                Label("damage"),
                (OP["DAMAGE_OPPONENT"], 2, 0),
                Label("done"),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram("torch_mana", ((OP["ADD_MANA"], 3, 2), (OP["END"], 0, 0))),
        EffectProgram("torch_damage", ((OP["DAMAGE_TARGET"], 4, 0), (OP["END"], 0, 0))),
        EffectProgram(
            "torch_emblem",
            (
                (
                    OP["CREATE_CAST_DAMAGE_EMBLEM"],
                    ProgramRef("torch_emblem_damage"),
                    119530,
                ),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "torch_emblem_damage", ((OP["DAMAGE_TARGET"], 5, 0), (OP["END"], 0, 0))
        ),
    ),
    loyalty_abilities=(
        LoyaltyAbilitySpec(103346, 1, "torch_exile_cast"),
        LoyaltyAbilitySpec(76660, 1, "torch_mana"),
        LoyaltyAbilitySpec(
            101548, -3, "torch_damage", target_filter=TARGET_FILTER["CREATURE"]
        ),
        LoyaltyAbilitySpec(103349, -7, "torch_emblem"),
    ),
)
