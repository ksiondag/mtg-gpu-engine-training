"""Loyalty activation, a temporary team boost and two untargeted group effects."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram, LoyaltyAbilitySpec
from mtgai.rules.schema import CARD_KIND, EVENT, KEYWORD, OP, RELATION

SPEC = CardSpec(
    definition=106487,
    kind=CARD_KIND["PLANESWALKER"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "unrelenting_cadet",
            ((OP["CREATE_TOKENS"], 106551, 1), (OP["END"], 0, 0)),
        ),
        EffectProgram(
            "unrelenting_team",
            (
                (OP["MODIFY_CONTROLLER_CREATURES"], 1, 0),
                (OP["GRANT_CONTROLLER_CREATURES_KEYWORDS"], KEYWORD["HASTE"], 0),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "unrelenting_hand",
            (
                (OP["DISCARD_CONTROLLER_HAND"], 0, 0),
                (OP["COUNT_CONTROLLER_CREATURES"], 0, 0),
                (OP["DRAW_CONTROLLER_VALUE"], 0, 0),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "unrelenting_damage",
            (
                (OP["DAMAGE_CREATURES_EXCEPT_CONTROLLER_TOKENS"], 4, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            208372,
            EVENT["LOYALTY_ACTIVATED"],
            "unrelenting_cadet",
            relation=RELATION["CONTROLLER"],
        ),
    ),
    loyalty_abilities=(
        LoyaltyAbilitySpec(143817, 1, "unrelenting_team"),
        LoyaltyAbilitySpec(208373, -2, "unrelenting_hand"),
        LoyaltyAbilitySpec(208374, -3, "unrelenting_damage"),
    ),
)
