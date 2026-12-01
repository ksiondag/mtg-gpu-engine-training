import json

import pytest

from mtgai import cards


@pytest.fixture(scope="module")
def fra():
    return cards.load_set("FRA")


def test_set_contents(fra):
    roles = {role: len(fra.with_role(role)) for role in cards.ROLES}
    assert roles == {"draft": 290, "basic": 5, "face": 21, "token": 15}
    rarities = [c.rarity for c in fra.with_role("draft")]
    assert {r: rarities.count(r) for r in set(rarities)} == {
        "common": 82,
        "uncommon": 110,
        "rare": 70,
        "mythic": 28,
    }


def test_a_card_in_standard_notation(fra):
    card = fra.card(106230)
    assert card.name == "Enlightened Confidant"
    assert card.mana_cost == "{1}{W}"
    assert card.cost_symbols == ("1", "W")
    assert card.mana_value == 2
    assert (card.power, card.toughness, card.colors) == ("2", "1", "W")
    assert card.rules[0] == cards.Rule(text="Lifelink", ability_id=12)


def test_mana_value_of_hybrid_and_x_costs():
    card = cards.Card(1, "t", "draft", "Sorcery", "common", mana_cost="{X}{2/W}{W/U}")
    assert card.cost_symbols == ("X", "2/W", "W/U")
    assert card.mana_value == 3


def test_rules_text_uses_standard_symbols(fra):
    texts = [rule.text for card in fra.cards.values() for rule in card.rules]
    assert any("{T}" in text for text in texts)
    assert not any("{o" in text for text in texts)


def test_loyalty_abilities_and_modes(fra):
    planeswalkers = [c for c in fra.cards.values() if "Planeswalker" in c.types]
    for card in planeswalkers:
        costs = [r.loyalty_cost for r in card.rules if r.loyalty_cost is not None]
        assert costs, card.name
    chandra = next(c for c in planeswalkers if c.name == "Chandra, Chill of Compliance")
    assert [r.loyalty_cost for r in chandra.rules] == [1, 1, "-X", -6]
    modal = [r for c in fra.cards.values() for r in c.rules if r.modal_children]
    assert len(modal) == 20
    for rule in modal:
        low, high = rule.modal_choose
        assert 1 <= low <= high <= len(rule.modal_children)
    epiphany = next(c for c in fra.cards.values() if c.name == "Sublime Epiphany")
    assert [r.modal_choose for r in epiphany.rules if r.modal_children] == [(1, 5)]


def test_planeswalkers_have_loyalty_not_toughness(fra):
    jace = fra.card(106270)
    assert jace.loyalty == 3 and jace.toughness is None
    walkers = [c for c in fra.cards.values() if "Planeswalker" in c.types]
    assert len(walkers) == 9 and all(c.loyalty is not None for c in walkers)


def test_faces_tokens_and_printings_link_up(fra):
    parents = [c for c in fra.cards.values() if c.prepared_face]
    assert len(parents) == 21
    assert {fra.card(c.prepared_face).role for c in parents} == {"face"}
    pridemate = next(c for c in fra.with_role("token") if c.name == "Ajani's Pridemate")
    assert pridemate.colors == "W"
    assert fra.card(pridemate.created_by[0][0]).name == "Ajani Resolute"
    assert len(fra.alternate_printings) == 1147
    printing, canonical = next(iter(fra.alternate_printings.items()))
    assert fra.card(printing) is fra.card(canonical)


def test_booster_sheets_cover_the_draftable_cards():
    booster = cards.load_booster("FRA")
    assert len(booster.echoed_pairs) == 43
    assert sum(len(ids) for ids in booster.sheets.values()) == 295


def write_set(tmp_path, monkeypatch, card_rows, pairs=()):
    data = {
        "set": "TST",
        "name": "Test",
        "cards": card_rows,
        "alternate_printings": {"pairs": list(pairs)},
    }
    (tmp_path / "tst.json").write_text(json.dumps(data))
    monkeypatch.setattr(cards, "CARD_DIRECTORY", tmp_path)
    cards.load_set.cache_clear()


GOOD = {
    "arena_id": 1,
    "name": "Bear",
    "role": "draft",
    "rarity": "common",
    "types": "Creature",
}


@pytest.mark.parametrize(
    ("change", "message"),
    [
        ({"surprise": 1}, "unknown fields"),
        ({"role": "promo"}, "unknown role"),
        ({"rarity": "legendary"}, "unknown rarity"),
        ({"colors": "WP"}, "unknown colors"),
        ({"mana_cost": "1G"}, "not a sequence of symbols"),
        ({"mana_cost": "{G}{P}"}, "unknown mana symbol"),
        ({"rarity": None}, "need a rarity"),
        ({"types": "Planeswalker"}, "loyalty belongs to planeswalkers"),
        ({"prepared_face": 99}, "prepared face 99 is missing"),
    ],
)
def test_bad_cards_are_rejected(tmp_path, monkeypatch, change, message):
    write_set(tmp_path, monkeypatch, [dict(GOOD, **change)])
    with pytest.raises(ValueError, match=message):
        cards.load_set("TST")


def test_bad_set_structure_is_rejected(tmp_path, monkeypatch):
    write_set(tmp_path, monkeypatch, [GOOD, GOOD])
    with pytest.raises(ValueError, match="duplicate Arena ID"):
        cards.load_set("TST")
    write_set(tmp_path, monkeypatch, [GOOD], pairs=[[1, 1]])
    with pytest.raises(ValueError, match="alternate printing"):
        cards.load_set("TST")
    write_set(tmp_path, monkeypatch, [GOOD])
    assert cards.load_set("TST").card(1).name == "Bear"
    cards.load_set.cache_clear()
