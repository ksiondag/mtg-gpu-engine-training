"""Full Proxy composes Flash, Empower and an independent next-cast grant."""

from mtgai.rules.ability_specs import SelfSacrificeCostSpec, TriggerSpec
from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, OP, PREDICATE, ZONE

SPEC = CardSpec(
    definition=106271,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    flash=True,
    activations=(
        ActivationSpec(
            208138,
            ZONE["battlefield"],
            "{U}",
            "proxy_next_spell",
            source_move_to=ZONE["graveyard"],
            self_sacrifice=SelfSacrificeCostSpec("creature"),
        ),
    ),
    triggers=(
        TriggerSpec(
            ability=208137,
            event=EVENT["ZONE_CHANGED"],
            program="proxy_empower_jace",
            to_zone=ZONE["battlefield"],
            predicate=PREDICATE["SOURCE_SUBJECT"],
        ),
    ),
    programs=(
        EffectProgram(
            "proxy_empower_jace", ((OP["EMPOWER"], 106555, 3), (OP["END"], 0, 0))
        ),
        EffectProgram(
            "proxy_next_spell",
            ((OP["GRANT_NEXT_SPELL_UNCOUNTERABLE"], 0, 0), (OP["END"], 0, 0)),
        ),
    ),
)
