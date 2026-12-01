"""Traxos composes one cast-type union, source untap and own-step restriction."""

from mtgai.rules.ability_specs import EventCastTypesSpec, StaticAbilitySpec, TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import (
    CARD_KIND,
    CARD_TYPE,
    EVENT,
    KEYWORD,
    OP,
    RELATION,
    STATIC_RULE,
)

SPEC = CardSpec(
    definition=106525,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["TRAMPLE"],
    triggers=(
        TriggerSpec(
            208423,
            EVENT["SPELL_CAST"],
            "scourge_untap",
            relation=RELATION["CONTROLLER"],
            cast_types=EventCastTypesSpec(
                CARD_TYPE["ARTIFACT"] | CARD_TYPE["CREATURE"]
            ),
        ),
    ),
    statics=(StaticAbilitySpec(86621, STATIC_RULE["SELF_SKIP_CONTROLLER_UNTAP"]),),
    programs=(
        EffectProgram("scourge_untap", ((OP["UNTAP_SOURCE"], 0, 0), (OP["END"], 0, 0))),
    ),
)
