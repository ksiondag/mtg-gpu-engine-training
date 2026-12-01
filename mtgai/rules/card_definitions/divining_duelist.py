"""One ETB parent with a mode chosen during trigger placement."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import (
    CardSpec,
    EffectProgram,
    SpellModeSpec,
    TriggerModesSpec,
)
from mtgai.rules.schema import CARD_KIND, EVENT, OP, PREDICATE, TARGET_FILTER, ZONE

SPEC = CardSpec(
    definition=106255,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    flash=True,
    triggers=(
        TriggerSpec(
            208112,
            EVENT["ZONE_CHANGED"],
            "duelist_loot",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
    trigger_modes=(
        TriggerModesSpec(
            208112,
            (
                SpellModeSpec(61212, "duelist_tap", TARGET_FILTER["CREATURE"]),
                SpellModeSpec(61904, "duelist_untap", TARGET_FILTER["CREATURE"]),
                SpellModeSpec(166559, "duelist_loot"),
            ),
        ),
    ),
    programs=(
        EffectProgram("duelist_tap", ((OP["UNTAP_TARGET"], 0, 1), (OP["END"], 0, 0))),
        EffectProgram("duelist_untap", ((OP["UNTAP_TARGET"], 0, 0), (OP["END"], 0, 0))),
        EffectProgram(
            "duelist_loot",
            (
                (OP["DRAW_CONTROLLER"], 0, 0),
                (OP["DISCARD_CONTROLLER"], 0, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
