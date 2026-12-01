"""Physical Jace composes current Island count, delayed defense and library exile."""

from mtgai.rules.card_specs import CardSpec, EffectProgram, LoyaltyAbilitySpec
from mtgai.rules.programs import ProgramRef
from mtgai.rules.schema import CARD_KIND, OP, SUBTYPE

SPEC = CardSpec(
    definition=106461,
    kind=CARD_KIND["PLANESWALKER"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "jace_island_empower",
            (
                (OP["COUNT_CONTROLLER_ISLANDS"], 0, 0),
                (OP["EMPOWER_VALUE"], 106555, 0),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "jace_defense",
            (
                (
                    OP["REGISTER_ATTACK_DEFENSE"],
                    ProgramRef("jace_attacker_shrink"),
                    208432,
                ),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "jace_attacker_shrink",
            (
                (OP["MODIFY_EVENT_SUBJECT"], -5, 0),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "jace_library_exile",
            (
                (OP["EXILE_OPPONENT_LIBRARIES_EXCEPT_BOTTOM"], 0, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    loyalty_abilities=(
        LoyaltyAbilitySpec(210883, 1, "jace_island_empower"),
        LoyaltyAbilitySpec(208336, -3, "jace_defense"),
        LoyaltyAbilitySpec(208337, 0, "jace_library_exile", SUBTYPE["JACE"], 25),
    ),
)
