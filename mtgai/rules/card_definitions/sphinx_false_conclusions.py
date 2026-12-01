"""Full Sphinx uses shared attack loot and departure-time copiable values."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, CONDITION, EVENT, KEYWORD, OP, PREDICATE, ZONE

SPEC = CardSpec(
    definition=106267,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    flash=True,
    keywords=KEYWORD["FLYING"],
    triggers=(
        TriggerSpec(
            145220,
            EVENT["ATTACK_DECLARED"],
            "sphinx_attack_loot",
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
        TriggerSpec(
            208128,
            EVENT["ZONE_CHANGED"],
            "sphinx_death_copy",
            from_zone=ZONE["battlefield"],
            to_zone=ZONE["graveyard"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
            subject_token=0,
            condition=CONDITION["SOURCE_NONTOKEN"],
        ),
    ),
    programs=(
        EffectProgram(
            "sphinx_attack_loot",
            (
                (OP["DRAW_CONTROLLER"], 0, 0),
                (OP["DISCARD_CONTROLLER"], 0, 0),
                (OP["END"], 0, 0),
            ),
        ),
        EffectProgram(
            "sphinx_death_copy",
            ((OP["COPY_SOURCE_TOKEN"], 0, 0), (OP["END"], 0, 0)),
        ),
    ),
)
