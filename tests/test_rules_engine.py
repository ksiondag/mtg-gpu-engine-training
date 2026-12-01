"""The rules engine on the GPU: source assembly, then real games.

The GPU tests compile the engine once (about five minutes cold, then cached
under the data root) and skip when CUDA is unavailable.
"""

import re

from engine_games import CRIER, DECK, MODES, PLAINS, owned, play, start
import pytest

from mtgai.rules import schema as a
from mtgai.rules.engine_source import source
from mtgai.rules.positions import fresh_game


def test_source_inlines_every_include():
    text = source()
    assert not re.search(r'^#include "', text, re.M)
    defines = re.findall(r"^#define (\w+)", text, re.M)
    assert len(defines) == len(set(defines))
    assert 'extern "C" __global__ void rules_advance(' in text
    assert "rules/effect_programs.cuh" in text and "interpreted.cuh" not in text


@pytest.fixture(scope="module")
def module():
    torch = pytest.importorskip("torch")
    if not torch.cuda.is_available():
        pytest.skip("needs CUDA")
    from mtgai.rules.engine_source import module

    return module(torch.cuda.current_device())


def test_a_fresh_game_plays_out(module):
    from mtgai.rules.batch import RulesBatch

    batch = RulesBatch(
        [fresh_game([DECK, DECK], chooser=0, shuffle_seed=40)], module=module
    )
    start(batch, 40)
    header = batch.header(0)
    assert MODES[header["mode"]] == "PRIORITY" and header["turn"] == 1
    for player in (0, 1):
        assert len(owned(batch, "hand", player)) == 7
    actions = play(batch, turns=6)
    header = batch.header(0)
    assert header["error"] == 0
    assert actions["land"] >= 6 and actions["cast"] >= 4
    assert header["life0"] < 20 and header["life1"] < 20
    creatures = sum(len(owned(batch, "battlefield", p, CRIER)) for p in (0, 1))
    assert creatures >= 4


def test_the_same_seed_replays_identically(module):
    from mtgai.rules.batch import RulesBatch

    finals = []
    for _ in range(2):
        batch = RulesBatch(
            [fresh_game([DECK, DECK], chooser=0, shuffle_seed=7)], module=module
        )
        start(batch, 7)
        play(batch, turns=4)
        finals.append((batch.objects[0].tolist(), batch.headers[0].tolist()))
    assert finals[0] == finals[1]


def test_reloading_a_played_position_reproduces_its_state(module):
    """A position rebuilt from zones alone gets the state rows the engine wrote."""
    from mtgai.rules.batch import RulesBatch, shared_tables
    from mtgai.rules.positions import load

    batch = RulesBatch(
        [fresh_game([DECK, DECK], chooser=0, shuffle_seed=41)], module=module
    )
    start(batch, 41)
    play(batch, turns=4)
    h = batch.header(0)
    objects = batch.objects[0].tolist()[:81]
    entry = a.TURN_OBJECT["entry_turn"]
    battlefield = [
        s for s in range(1, 81) if objects[s][a.F["zone"]] == a.ZONE["battlefield"]
    ]
    assert battlefield
    position = dict(
        objects=[None] + objects[1:],
        context=dict(
            turn=h["turn"],
            phase=h["turn_step"],
            active=h["active"],
            priority=h["priority"],
        ),
        entered=[[s, batch.turn_objects[0, s, entry].item()] for s in battlefield],
    )
    cards = {r[a.CARD["definition"]]: r for r in shared_tables()["definitions"]}
    state = load(position, cards)
    for slot in battlefield:
        assert state["stats"][slot] == batch.stats[0, slot].tolist()
        assert state["combat"][slot] == batch.combat[0, slot].tolist()


def test_a_loaded_position_resumes(module):
    from mtgai.rules.batch import RulesBatch

    B, L = a.ZONE["battlefield"], a.ZONE["library"]
    objects = [None] + [
        dict(definition=PLAINS, owner=p, zone=L) for p in (0, 1) for _ in range(10)
    ]
    attacker, fresh = 21, 22
    objects += [dict(definition=CRIER, owner=0, zone=B)] * 2
    position = dict(
        objects=objects,
        context=dict(
            turn=5, phase=a.STEP["FIRST_MAIN"], active=0, priority=0, life=[20, 7]
        ),
        entered=[[fresh, 5]],
        library_order=[list(range(1, 11)), list(range(11, 21))],
    )

    def to_attacks():
        batch = RulesBatch([position], module=module, slots=40)
        batch.enqueue(0, [[a.COMMAND["DRIVE_TURN"], 1, 0, 0, 0]])
        batch.advance(512)
        while MODES[batch.header(0)["mode"]] == "PRIORITY":
            batch.enqueue(
                0, [[a.COMMAND["PASS"], batch.header(0)["priority"], 0, 0, 0]]
            )
            batch.advance(512)
        assert batch.header(0)["turn_step"] == a.STEP["DECLARE_ATTACKERS"]
        return batch

    batch = to_attacks()
    rows = [[s, 1, a.DEFENDER["PLAYER"], 1, 0] for s in (attacker, fresh)]
    batch.submit_declaration(0, "DECLARE_ATTACKERS", 0, rows)
    batch.advance(512)
    # The creature that entered this turn cannot attack.
    assert batch.header(0)["error"] == a.ERROR["COMMAND"]

    batch = to_attacks()
    batch.submit_declaration(0, "DECLARE_ATTACKERS", 0, rows[:1])
    batch.advance(512)
    play(batch, turns=5)
    assert batch.header(0)["error"] == 0
    assert batch.header(0)["life1"] == 4
