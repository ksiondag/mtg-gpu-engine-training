"""Complete Chill printing composes loyalty, look, restricted mana and emblems."""

from mtgai.rules.card_specs import CardSpec, EffectProgram, LoyaltyAbilitySpec
from mtgai.rules.programs import ProgramRef
from mtgai.rules.schema import CARD_KIND, CARD_TYPE, LOOK, OP, TARGET_FILTER, F

SPEC = CardSpec(
    definition=106457,
    kind=CARD_KIND["PLANESWALKER"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "chill_surveil",
            (
                (OP["LOOK_ONE"], LOOK["SURVEIL"], 1),
                (
                    OP["RETURN_SURVEILLED_CARDS"],
                    CARD_TYPE["CREATURE"] | CARD_TYPE["LAND"],
                    0,
                ),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "chill_mana", ((OP["ADD_NONCREATURE_SPELL_MANA"], 1, 1), (OP["END"], 0, 0))
        ),
        EffectProgram(
            "chill_stun",
            (
                (OP["UNTAP_TARGET"], 0, 1),
                (OP["ADD_TARGET_CHOSEN_X_COUNTER"], F["stun_counters"], 0),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "chill_emblem",
            (
                (OP["CREATE_CAST_EMBLEM"], ProgramRef("chill_emblem_draw"), 141816),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "chill_emblem_draw", ((OP["DRAW_CONTROLLER"], 0, 0), (OP["END"], 0, 0))
        ),
    ),
    loyalty_abilities=(
        LoyaltyAbilitySpec(208328, 1, "chill_surveil"),
        LoyaltyAbilitySpec(208329, 1, "chill_mana"),
        LoyaltyAbilitySpec(
            208330,
            0,
            "chill_stun",
            target_filter=TARGET_FILTER["ARTIFACT_OR_CREATURE"],
            variable_cost=True,
        ),
        LoyaltyAbilitySpec(208331, -6, "chill_emblem"),
    ),
)
