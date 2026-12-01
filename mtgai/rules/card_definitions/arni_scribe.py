"""Arni composes occurrence entry filters, source untap and mandatory looting."""

from mtgai.rules.ability_specs import TriggerSpec
from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import CARD_KIND, EVENT, OP, PREDICATE, RELATION, ZONE

SPEC = CardSpec(
    definition=106456,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    programs=(
        EffectProgram("arni_untap", ((OP["UNTAP_SOURCE"], 0, 0), (OP["END"], 0, 0))),
        EffectProgram(
            "arni_loot",
            (
                (OP["DRAW_CONTROLLER"], 0, 0),
                (OP["DISCARD_CONTROLLER"], 0, 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
    triggers=(
        TriggerSpec(
            ability=208327,
            event=EVENT["ZONE_CHANGED"],
            program="arni_untap",
            to_zone=ZONE["battlefield"],
            creature=1,
            relation=RELATION["CONTROLLER"],
            predicate=PREDICATE["OTHER_SUBJECT"],
            subject_token=0,
        ),
    ),
    activations=(
        ActivationSpec(
            ability=1186,
            source_zone=ZONE["battlefield"],
            cost="",
            program="arni_loot",
            tap=True,
        ),
    ),
)
