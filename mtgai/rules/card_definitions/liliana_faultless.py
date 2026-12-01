"""Exact Liliana is a creature: union-entry life and paid targeted protection."""

from mtgai.rules.ability_specs import (
    EventEntryTypesSpec,
    SelectedDiscardCostSpec,
    TriggerSpec,
)
from mtgai.rules.card_specs import ActivationSpec, CardSpec, EffectProgram
from mtgai.rules.schema import (
    CARD_KIND,
    CARD_TYPE,
    EVENT,
    KEYWORD,
    OP,
    PREDICATE,
    RELATION,
    TARGET_FILTER,
    ZONE,
)

SPEC = CardSpec(
    definition=106445,
    kind=CARD_KIND["CREATURE"],
    program="permanent_spell",
    triggers=(
        TriggerSpec(
            ability=208310,
            event=EVENT["ZONE_CHANGED"],
            program="greenhouse_entry_life",
            to_zone=ZONE["battlefield"],
            relation=RELATION["CONTROLLER"],
            predicate=PREDICATE["OTHER_SUBJECT"],
            entry_types=EventEntryTypesSpec(
                CARD_TYPE["CREATURE"] | CARD_TYPE["PLANESWALKER"]
            ),
        ),
    ),
    activations=(
        ActivationSpec(
            ability=208311,
            source_zone=ZONE["battlefield"],
            cost="{1}",
            program="liliana_faultless_protect",
            target_filter=TARGET_FILTER["OTHER_CONTROLLED_CREATURE_OR_PLANESWALKER"],
            tap=True,
            selected_discard=SelectedDiscardCostSpec(),
        ),
    ),
    programs=(
        EffectProgram(
            "liliana_faultless_protect",
            (
                (OP["GRANT_TARGET_KEYWORDS"], KEYWORD["HEXPROOF"], 0),
                (OP["END"], 0, 0),
            ),
        ),
    ),
)
