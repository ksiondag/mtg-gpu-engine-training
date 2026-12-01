"""One grouped opponent-damage occurrence and a current-team EOT modifier."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, KEYWORD, OP, PREDICATE

SPEC = CardSpec(
    definition=106319,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    keywords=KEYWORD["MENACE"],
    triggers=(
        TriggerSpec(
            208182,
            EVENT["NONCOMBAT_DAMAGE_PLAYER"],
            "master_of_barbs_team",
            predicate=PREDICATE["OPPONENT_NONCOMBAT_DAMAGE_GROUP"],
        ),
    ),
    programs=(
        EffectProgram(
            "master_of_barbs_team",
            ((OP["MODIFY_CONTROLLER_CREATURES"], 1, 0), (OP["END"], 0, 0)),
        ),
    ),
)
