from functools import cache

import pytest

from mtgai.rules import schema as a
from mtgai.rules.batch import shared_tables
from mtgai.rules.positions import PositionError, fresh_game, load

PLAINS, CRIER = 106527, 106229
DECK = [PLAINS] * 16 + [CRIER] * 24
B, H, L = a.ZONE["battlefield"], a.ZONE["hand"], a.ZONE["library"]


@cache
def cards():
    return {row[a.CARD["definition"]]: row for row in shared_tables()["definitions"]}


def board(**extra):
    objects = [None]
    objects += [
        dict(definition=PLAINS, owner=p, zone=L) for p in (0, 1) for _ in range(8)
    ]
    objects.append(dict(definition=CRIER, owner=0, zone=B))
    objects.append(dict(definition=CRIER, owner=1, zone=H))
    position = dict(
        objects=objects,
        context=dict(turn=3, phase=a.STEP["FIRST_MAIN"], active=0, priority=0),
    )
    position.update(extra)
    return position


def test_fresh_game_is_an_opening():
    state = load(fresh_game([DECK, DECK], chooser=1, shuffle_seed=5), cards(), 96)
    header = state["headers"]
    assert header[a.H["mode"]] == a.MODE["OPENING"]
    assert header[a.H["opening_chooser"]] == 1
    assert header[a.H["shuffle_rng"]] == 5
    assert [header[a.H["life0"]], header[a.H["life1"]]] == [20, 20]
    assert len(state["objects"]) == 81 and len(state["turn_objects"]) == 96
    owners = [row[a.F["owner"]] for row in state["objects"][1:]]
    assert owners.count(0) == owners.count(1) == 40


def test_printed_characteristics_on_the_battlefield():
    state = load(board(), cards())
    s = a.STAT
    crier, hidden = state["stats"][17], state["stats"][18]
    assert crier[s["power"]] == 3 and crier[s["toughness"]] == 1
    assert crier[s["types"]] == a.CARD_TYPE["CREATURE"]
    assert crier[s["mana_value"]] == 2 and crier[s["known"]] == 1
    # A card in hand has no current characteristics until it is public.
    assert hidden[s["types"]] == -1 and hidden[s["known"]] == 0
    assert state["objects"][17][a.F["creature"]] == 1


def test_characteristic_overrides():
    state = load(board(characteristics={17: dict(power=5)}), cards())
    assert state["stats"][17][a.STAT["power"]] == 5
    assert state["stats"][17][a.STAT["toughness"]] == 1
    unknown = load(board(characteristics={17: dict(unknown=True)}), cards())
    assert unknown["stats"][17][a.STAT["known"]] == 0
    assert unknown["stats"][17][a.STAT["types"]] == -1


def test_summoning_sickness_follows_entered():
    c = a.COMBAT["controlled_since_start"]
    assert load(board(), cards())["combat"][17][c] == 1
    assert load(board(entered=[[17, 3]]), cards())["combat"][17][c] == 0
    state = load(board(entered=[[17, 3]]), cards())
    assert state["turn_objects"][17][a.TURN_OBJECT["entry_turn"]] == 3


def test_turn_history_and_counters():
    state = load(
        board(
            this_turn=dict(lands_played=[1, 0], cards_drawn=[2, 0]),
            player_counters=[[3, 0, 0, 0, 0], [0, 0, 0, 0, 0]],
        ),
        cards(),
    )
    header = state["headers"]
    assert header[a.H["lands_played0"]] == 1
    assert header[a.H["cards_drawn0"]] == 2
    assert header[a.H["player_counter0_poison"]] == 3


def test_library_order():
    order = [list(range(1, 9)), list(range(16, 8, -1))]
    state = load(board(library_order=order), cards())
    ranks = [row[a.TURN_OBJECT["library_rank"]] for row in state["turn_objects"]]
    assert ranks[1] == 0 and ranks[8] == 7 and ranks[16] == 0
    with pytest.raises(PositionError, match="library_order"):
        load(board(library_order=[[1, 2], None]), cards())


@pytest.mark.parametrize(
    "change, message",
    [
        (dict(context=dict(turn=1)), "context.phase is required"),
        (dict(characteristics={17: dict(wings=1)}), "unknown characteristics"),
        (dict(entered=[[18, 3]]), "not on the battlefield"),
        (dict(this_turn=dict(spells=[1, 1])), "unknown histories"),
        (dict(mana=[[1, 0, 0, 0, 0, 0]]), "two six-color pools"),
        (dict(restricted_mana=[[0, 0, 1, 1]]), "exceeds the mana pool"),
    ],
)
def test_invalid_positions_are_refused(change, message):
    with pytest.raises(PositionError, match=message):
        load(board(**change), cards())


def test_unknown_cards_are_refused():
    position = board()
    position["objects"][17] = dict(definition=1, owner=0, zone=B)
    with pytest.raises(PositionError, match="not in the card set"):
        load(position, cards())
