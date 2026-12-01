"""Full Ingris composes occurrence-sourced damage, exact Cadet and team haste."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, KEYWORD, OP, RELATION, ZONE

SPEC = CardSpec(
    definition=106374,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["FLYING"],
    programs=(
        EffectProgram(
            "ingris_attacker_damage",
            ((OP["DAMAGE_EVENT_SUBJECT_OPPONENTS"], 1, 0), (OP["END"], 0, 0)),
        ),
        EffectProgram(
            "ingris_cadet_haste",
            (
                (OP["CREATE_TOKENS"], 106551, 1),
                (OP["GRANT_CONTROLLER_CREATURES_KEYWORDS"], KEYWORD["HASTE"], 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            208240,
            EVENT["ATTACK_DECLARED"],
            "ingris_attacker_damage",
            relation=RELATION["CONTROLLER"],
            creature=1,
        ),
    ),
    activations=(
        ActivationSpec(208241, ZONE["battlefield"], "{4}", "ingris_cadet_haste"),
    ),
)
