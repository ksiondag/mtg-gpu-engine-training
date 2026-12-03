"""Sealed play: the fixed deck-building rule, and games on the CPU engine."""

from collections import Counter
import shutil

import pytest

from mtgai.learner.boosters import boosters
from mtgai.play import sealed_deck as sd
from mtgai.play.mana import BASICS, Board, Permanent, payment_options, source_spec

WHITE, GREEN = 1, 16


def test_payment_options_read_both_notations():
    assert payment_options("{2}{W/U}") == payment_options("o2o(W/U)")
    assert payment_options("{2}{W/U}") == [(2, ("U",)), (2, ("W",))]
    assert payment_options("{X}{G}{G}") == [(0, ("G", "G"))]


def test_a_board_pays_with_the_right_colors():
    board = Board()
    for card in (106526, 106534):  # Plains, Forest.
        board.permanents.append(Permanent(card, 0, source_spec(card), land=True))
    assert board.pay(1, ("G",))
    assert not board.pay(0, ("W",))  # Both lands are tapped now.


def test_routes_follow_castability_and_required_colors():
    # Charge the Sanctum costs {2}{R/W}: castable in white alone, needing white.
    assert sd.requirement_mask(106360, WHITE) == WHITE
    assert sd.requirement_mask(106360, GREEN) is None


def test_a_built_deck_is_legal_for_its_pool():
    pool, _ = boosters().sealed_pool(3)
    route = sd.possible_routes(pool)[0]
    deck = sd.build(pool, route, seed=1, screen_trials=4, trials=8, final_trials=8)
    assert deck["status"] == "built"
    sd.validate(pool, deck["spells"], deck["lands"], route)
    assert len(deck["spells"]) + len(deck["lands"]) == 40
    assert len(deck["lands"]) in sd.LAND_COUNTS


def test_best_deck_returns_main_and_sideboard_from_the_pool():
    pool, _ = boosters().sealed_pool(4)
    routes = sd.possible_routes(pool)[:3]
    deck = sd.best_deck(pool, seed=2, routes=routes)
    # Pool cards end up in exactly one of main and sideboard; added basics
    # come from outside the pool.
    in_main = Counter(c for c in deck["main"] if c not in BASICS)
    assert in_main + Counter(deck["sideboard"]) == Counter(
        c for c in pool if c not in BASICS
    ) + Counter(c for c in deck["sideboard"] if c in BASICS)
    assert len(deck["main"]) == 40


@pytest.mark.skipif(shutil.which("g++") is None, reason="needs g++")
def test_a_cpu_game_plays_to_the_end(tmp_path, monkeypatch):
    """The whole engine compiled as C++ (about a minute cold), one game to its end."""
    pytest.importorskip("torch")
    monkeypatch.setenv("MTGAI_CUDA_CACHE_DIR", str(tmp_path))
    from mtgai.rules.training import CATALOG, GpuTrainingBatch

    plains, crier = 106526, 106229
    deck = [plains] * 16 + [crier] * 24
    engine = GpuTrainingBatch(
        [[deck, deck]], seeds=[3], catalog_path=str(CATALOG), device="cpu"
    )
    try:
        for step in range(3000):
            frame = engine.observe()
            if int(frame["status"][0]) >= 2:
                break
            if int(frame["status"][0]) == 1:
                legal = frame["candidate_mask"][0].nonzero().flatten()
                choice = legal[step % len(legal)].reshape(1)
                engine.step_selected(choice, frame["status"] == 1)
            engine.advance(256)
        frame = engine.observe()
    finally:
        engine.close()
    assert int(frame["status"][0]) == 2
    assert int(frame["errors"][0]) == 0
    assert sorted(frame["rewards"][0].tolist()) == [-1.0, 1.0]
