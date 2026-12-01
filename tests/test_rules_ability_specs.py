from functools import cache

import pytest

from mtgai.cards import load_set
from mtgai.rules import ability_specs as specs
from mtgai.rules import subtypes, target_filters
from mtgai.rules.programs import Label, ProgramRef, assemble
from mtgai.rules.schema import (
    CARD_TYPE,
    CREATURE_TYPE_ID,
    EVENT,
    EVENT_MASK_LIMIT,
    OP,
    PREDICATE,
    TARGET_FILTER,
    TARGET_FLAG,
    ZONE,
    F,
)


@cache
def rules_text():
    return "\n".join(
        rule.text for card in load_set("FRA").cards.values() for rule in card.rules
    )


def test_assemble_resolves_procedures_and_local_labels():
    rows, starts = assemble(
        {
            "parent": [
                (OP["BRANCH"], ProgramRef("child"), "done"),
                Label("done"),
                (OP["END"], 0, 0),
            ],
            "child": [(OP["BRANCH"], "done", "done"), Label("done"), (OP["END"], 0, 0)],
        }
    )
    assert starts == {"parent": 0, "child": 2}
    assert rows == (
        (OP["BRANCH"], 2, 1),
        (OP["END"], 0, 0),
        (OP["BRANCH"], 3, 3),
        (OP["END"], 0, 0),
    )


def test_assemble_rejects_unknown_names():
    with pytest.raises(ValueError, match="Unknown effect procedure: missing"):
        assemble({"a": [(OP["BRANCH"], ProgramRef("missing"), 0)]})
    with pytest.raises(ValueError, match="Unknown label"):
        assemble({"a": [(OP["BRANCH"], "nowhere", 0)]})
    with pytest.raises(ValueError, match="Duplicate label"):
        assemble({"a": [Label("x"), Label("x"), (OP["END"], 0, 0)]})


def test_target_filter_qualifiers():
    creature = TARGET_FILTER["CREATURE"]
    assert target_filters.is_valid(creature | TARGET_FLAG["OPTIONAL"])
    assert target_filters.base(creature | TARGET_FLAG["OPTIONAL"]) == creature
    assert target_filters.with_legendary(creature) & TARGET_FLAG["LEGENDARY"]
    bounded = target_filters.with_maximum_power(creature, 3)
    assert target_filters.is_valid(bounded)
    assert bounded >> TARGET_FLAG["BOUND_SHIFT"] == 3
    with pytest.raises(ValueError, match="already has"):
        target_filters.with_minimum_toughness(bounded, 1)
    land = TARGET_FILTER["LAND"]
    assert target_filters.is_valid(land | TARGET_FLAG["OPTIONAL"])
    assert not target_filters.is_valid(land | TARGET_FLAG["LEGENDARY"])
    with pytest.raises(ValueError, match="no numeric bound"):
        target_filters.with_bound(land, 2)
    assert not target_filters.is_valid(TARGET_FILTER["SPELL_OR_CREATURE"] | 256)
    assert not target_filters.is_valid(-1)


def test_subtype_lists():
    names = subtypes.creature_type_names()
    assert len(names) == CREATURE_TYPE_ID["COUNT"]
    assert subtypes.creature_type_id(names[0]) == CREATURE_TYPE_ID["FIRST"]
    words = subtypes.printed_creature_types("Legendary Creature — Time Lord Warrior")
    assert words == subtypes.encode_creature_types(["Time Lord", "Warrior"])
    # A hyphenated type is not also read as its parts.
    assert subtypes.printed_creature_types("Assembly-Worker") == (
        subtypes.encode_creature_types(["Assembly-Worker"])
    )
    assert len(subtypes.creature_type_model_operands()) == len(names)
    with pytest.raises(ValueError, match="Not a creature type"):
        subtypes.creature_type_id("Jace")
    assert subtypes.printed_planeswalker_types("Legendary Planeswalker — Jace") == (
        subtypes.encode_planeswalker_types(["Jace"])
    )


def test_event_filter():
    scried, surveilled = EVENT["SCRIED"], EVENT["SURVEILLED"]
    assert specs.event_filter(EVENT["SPELL_CAST"]) == EVENT["SPELL_CAST"]
    assert specs.event_filter((scried, surveilled)) == -(
        (1 << scried) | (1 << surveilled)
    )
    assert specs.any_event(scried, surveilled) == (scried, surveilled)
    with pytest.raises(ValueError):
        specs.event_filter((scried, scried))
    late = max(EVENT.values())
    if late >= EVENT_MASK_LIMIT:
        with pytest.raises(ValueError):
            specs.event_filter((scried, late))


@pytest.mark.parametrize(
    "phrase",
    [
        specs.TargetCounterCostReductionSpec(F["counters"]).printed_restriction(),
        specs.GraveyardThresholdActivationSpec().printed_restriction(),
        specs.CompletedLookActivationSpec().printed_restriction(),
        specs.OpponentNoncombatDamageActivationSpec().printed_restriction(),
        specs.SelectedTapCostSpec(CARD_TYPE["ARTIFACT"], 2).printed_cost(),
        specs.SelectedDiscardCostSpec().printed_cost(),
        specs.SelectedDiscardCostSpec(legendary=True).printed_cost(),
        specs.SelectedOtherGraveyardCreatureExileCostSpec().printed_cost(),
        specs.SelfSacrificeCostSpec("creature").printed_cost(),
        specs.SelfSacrificeCostSpec("land").printed_cost(),
        specs.SelfExileCostSpec("The Echoverse Fulcrum").printed_cost(),
        specs.AttachedAnimationSpec(
            subtypes.creature_type_id("Construct"), 5, 5
        ).printed_text(),
        specs.GraveyardTypesPTSpec(1).printed_text("Tarmogoyf"),
    ],
)
def test_printed_phrases_appear_in_the_set(phrase):
    assert phrase in rules_text()


def test_specs_reject_unsupported_combinations():
    with pytest.raises(ValueError):
        specs.TargetCounterCostReductionSpec(F["loyalty"])
    with pytest.raises(ValueError):
        specs.SelectedSacrificeCostSpec(CARD_TYPE["INSTANT"])
    assert specs.SelectedSacrificeCostSpec(
        CARD_TYPE["ARTIFACT"] | CARD_TYPE["CREATURE"], other=True
    ).printed_cost() == ("Sacrifice another artifact or creature")
    with pytest.raises(ValueError, match="Unsupported object-target role"):
        specs.TargetRolesSpec(TARGET_FILTER["SPELL"], TARGET_FILTER["CREATURE"])
    with pytest.raises(ValueError, match="raw predicate"):
        specs.TriggerSpec(1, EVENT["SPELL_CAST"], "p", predicate=999)
    with pytest.raises(ValueError, match="zone movement"):
        specs.TriggerSpec(1, EVENT["SPELL_CAST"], "p", subject_token=1)
    with pytest.raises(ValueError, match="exclusive entry"):
        specs.TriggerSpec(
            1,
            EVENT["SPELL_CAST"],
            "p",
            subject_power_min=specs.EventSubjectPowerMinSpec(2),
        )
    entry = specs.TriggerSpec(
        1,
        EVENT["ZONE_CHANGED"],
        "p",
        to_zone=ZONE["battlefield"],
        subject_power_min=specs.EventSubjectPowerMinSpec(2),
    )
    assert entry.predicate == PREDICATE["NONE"]
