from dataclasses import replace
from functools import cache

import pytest

from mtgai.cards import load_set
from mtgai.rules import card_abilities, card_catalog, card_specs, mana_cost, schema
from mtgai.rules.card_text import (
    color_mask,
    generic_self_reference,
    name_key,
    subtype_mask,
    type_mask,
)
from mtgai.rules.spell_modes import load_spell_modes


@cache
def catalog():
    return card_catalog.load_catalog()


@cache
def fra():
    return load_set("FRA")


def rows_by_id(rows, layout):
    return {row[layout["definition"]]: row for row in rows}


def test_every_card_and_printing_has_a_row():
    definitions, _ = catalog()
    ids = [row[schema.CARD["definition"]] for row in definitions]
    assert len(ids) == len(set(ids))
    cards = fra()
    expected = set(cards.alternate_printings)
    expected |= {spec.definition for spec in card_abilities.CARD_MODULES}
    expected |= {c.arena_id for c in cards.with_role("basic")}
    expected |= {card_catalog.YURIKO_BLADE, card_catalog.PROPHESIED_END}
    assert set(ids) == expected


def test_card_rows_follow_the_printed_card():
    definitions, _ = catalog()
    rows = rows_by_id(definitions, schema.CARD)
    card = schema.CARD
    for arena_id, row in rows.items():
        printed = fra().card(arena_id)
        cost = mana_cost.parse(printed.mana_cost)
        assert row[card["types"]] == type_mask(printed.types), printed.name
        assert row[card["subtypes"]] == subtype_mask(printed.subtypes)
        assert row[card["colors"]] == color_mask(printed)
        assert row[card["legendary"]] == ("Legendary" in printed.types)
        assert row[card["name_key"]] == name_key(printed.name) > 0
        if "Land" not in printed.types.split():
            assert row[card["mana_value"]] == cost.mana_value
            assert row[card["generic"]] == cost.generic
        if printed.loyalty is not None:
            assert row[card["loyalty"]] == printed.loyalty


def test_basic_lands_tap_for_their_color():
    definitions, activations = catalog()
    for color, name in enumerate(("Plains", "Island", "Swamp", "Mountain", "Forest")):
        (basic,) = [c for c in fra().with_role("basic") if c.name == name]
        abilities = [
            a
            for a in activations
            if a[schema.ACTIVATION["definition"]] == basic.arena_id
        ]
        assert len(abilities) == 1
        assert abilities[0][schema.ACTIVATION["mana"]] == 1
        assert abilities[0][schema.ACTIVATION["color"]] == color


def test_cosmetic_printings_copy_their_card():
    definitions, activations = catalog()
    rows = rows_by_id(definitions, schema.CARD)
    for printing, canonical in fra().alternate_printings.items():
        copy, original = list(rows[printing]), list(rows[canonical])
        copy[schema.CARD["definition"]] = canonical
        assert copy == original


def test_programs_are_linked():
    programs, starts = card_abilities.PROGRAMS, card_abilities.PROGRAM_STARTS
    assert all(len(row) == 3 and all(type(w) is int for w in row) for row in programs)
    for spec in card_abilities.CARD_MODULES:
        assert spec.program in starts
        for trigger in spec.triggers:
            assert trigger.program in starts
    definitions, _ = catalog()
    for row in definitions:
        assert 0 <= row[schema.CARD["program"]] < len(programs)


def test_templates_and_modes_build():
    templates = card_catalog.ability_templates()
    assert templates and all(len(row) == len(schema.SUB) for row in templates)
    modes = load_spell_modes()
    assert modes and all(len(row) == len(schema.SPELL_MODE) for row in modes)
    sublime = next(
        spec
        for spec in card_abilities.CARD_MODULES
        if fra().cards[spec.definition].name == "Sublime Epiphany"
    )
    # "Choose one or more" of five modes: every nonempty subset.
    rows = [
        r for r in modes if r[schema.SPELL_MODE["definition"]] == sublime.definition
    ]
    assert len(rows) == 2**5 - 1


def test_self_references():
    text = "Ruric Thar has hexproof as long as they haven't dealt combat damage yet."
    assert generic_self_reference(text, "Ruric Thar, Magecrusher") == (
        "This creature has hexproof as long as they haven't dealt combat damage yet."
    )
    assert generic_self_reference("When Kiora enters, draw.", "Kiora of Fire and Ashes")
    assert generic_self_reference("Draw a card.", "Kiora") == "Draw a card."


def spec_named(name):
    return next(
        spec
        for spec in card_abilities.CARD_MODULES
        if fra().cards[spec.definition].name == name
    )


@pytest.mark.parametrize(
    "name, change, message",
    [
        ("Afterthought Sentry", "cost", "declared cost"),
        ("Arcane Amphisbaena", "keywords", "every printed keyword"),
        ("Bestial Incursion", "flashback", "Flashback"),
    ],
)
def test_a_definition_that_contradicts_its_card_is_refused(
    monkeypatch, name, change, message
):
    spec = spec_named(name)
    if change == "cost":
        (activation,) = spec.activations
        broken = replace(spec, activations=(replace(activation, cost="{9}"),))
    elif change == "keywords":
        broken = replace(spec, keywords=0)
    else:
        broken = replace(spec, flashback=replace(spec.flashback, cost="{9}"))
    modules = tuple(broken if s is spec else s for s in card_abilities.CARD_MODULES)
    monkeypatch.setattr(card_catalog, "CARD_MODULES", modules)
    with pytest.raises(ValueError, match=message):
        card_catalog.load_catalog()


def test_definitions_are_unique_and_known():
    specs = card_specs.load_modules()
    assert len(specs) == len({s.definition for s in specs}) == 324
    assert all(s.definition in fra().cards for s in specs)


def test_mana_costs_in_standard_notation():
    cost = mana_cost.parse("{2}{W/U}{W/U}{X}{2/G}{C}")
    assert cost.generic == 2 and cost.x_symbols == 1
    assert cost.hybrid_count == 2 and cost.hybrid_mask == 0b11
    assert mana_cost.two_brid_counts(cost.two_brid) == (0, 0, 0, 0, 1)
    assert cost.colored == (0, 0, 0, 0, 0, 1)
    assert cost.mana_value == 2 + 2 + 2 + 1
    assert mana_cost.parse("").mana_value == 0
    for bad in ("2W", "{W/U}{B/R}", "{W/W}", "{o2}"):
        with pytest.raises(ValueError):
            mana_cost.parse(bad)
