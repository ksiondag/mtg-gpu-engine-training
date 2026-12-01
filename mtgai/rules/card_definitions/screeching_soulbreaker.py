"""Soulbreaker's own attack composes ordinary noncombat damage and life gain."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, KEYWORD, OP, PREDICATE, RELATION

SPEC = CardSpec(
    definition=106294,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["FLYING"],
    programs=(
        EffectProgram(
            "soulbreaker_attack",
            (
                (OP["DAMAGE_OPPONENT"], 1, 0),
                (OP["GAIN_CONTROLLER"], 1, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            ability=208158,
            event=EVENT["ATTACK_DECLARED"],
            program="soulbreaker_attack",
            relation=RELATION["CONTROLLER"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
)
