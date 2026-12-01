"""A live loyalty grant creates source-independent next-spell copy listeners."""

from mtgai.rules.ability_specs import GrantedLoyaltySpec, StaticAbilitySpec, TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.programs import ProgramRef
from mtgai.rules.schema import CARD_KIND, EVENT, OP, PREDICATE, STATIC_RULE, ZONE

SPEC = CardSpec(
    definition=106468,
    kind=CARD_KIND["ENCHANTMENT"],
    program="permanent_spell",
    programs=(
        EffectProgram(
            "cryomancer_empower",
            ((OP["EMPOWER"], 106555, 5), (OP["END"], 0, 0)),
        ),
        EffectProgram(
            "cryomancer_register_copy",
            (
                (OP["REGISTER_NEXT_SPELL_COPY"], ProgramRef("cryomancer_copy"), 208434),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "cryomancer_copy",
            ((OP["COPY_EVENT_SPELL"], 0, 0), (OP["END"], 0, 0)),
        ),
    ),
    triggers=(
        TriggerSpec(
            208320,
            EVENT["ZONE_CHANGED"],
            "cryomancer_empower",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
    statics=(
        StaticAbilitySpec(
            208344,
            STATIC_RULE["CONTROLLED_PLANESWALKERS_GRANTED_LOYALTY"],
            granted_loyalty=GrantedLoyaltySpec(
                208343,
                -3,
                "cryomancer_register_copy",
                "When you next cast an instant or sorcery spell this turn, copy that spell. You may choose new targets for the copy.",
            ),
        ),
    ),
)
