"""The training interface: games the learner drives through observe/step.

GPU tests share one compiled engine and policy module (several minutes cold,
cached afterwards) and skip without CUDA.
"""

import pytest

from mtgai.rules.training import CATALOG

PLAINS, SWAMP, CRIER, AMPHISBAENA = 106526, 106530, 106229, 106330
MONO = [PLAINS] * 16 + [CRIER] * 24
TWO = [PLAINS] * 8 + [SWAMP] * 8 + [CRIER] * 12 + [AMPHISBAENA] * 12


@pytest.fixture(scope="module")
def cuda():
    torch = pytest.importorskip("torch")
    if not torch.cuda.is_available():
        pytest.skip("needs CUDA")
    return torch


def play(engine, steps):
    """Choose valid candidate (step + game) mod count each decision."""
    import torch

    frames = []
    for step in range(steps):
        frame = engine.observe()
        frames.append({k: v.clone() for k, v in frame.items() if torch.is_tensor(v)})
        mask = frame["candidate_mask"]
        choice = torch.zeros(len(mask), dtype=torch.int64, device=mask.device)
        for game in range(len(mask)):
            valid = mask[game].nonzero().flatten()
            if len(valid):
                choice[game] = valid[(step + game) % len(valid)]
        active = (frame["status"] == 1) & mask.any(dim=1)
        if bool(active.any()):
            engine.step_selected(choice, active)
        engine.advance(256)
        if bool((frame["status"] >= 2).all()):
            break
    return frames


def test_decks_must_come_from_the_set(cuda):
    from mtgai.rules.training import GpuTrainingBatch

    with pytest.raises(ValueError, match="Decks"):
        GpuTrainingBatch([[MONO, [1] * 40]], seeds=[1], catalog_path=str(CATALOG))
    with pytest.raises(ValueError, match="Decks"):
        GpuTrainingBatch([[MONO, MONO[:39]]], seeds=[1], catalog_path=str(CATALOG))


def test_games_replay_identically(cuda):
    import torch

    from mtgai.rules.training import GpuTrainingBatch

    pairs = [[MONO, MONO], [MONO, TWO], [TWO, MONO], [TWO, TWO]]
    runs = []
    for _ in range(2):
        engine = GpuTrainingBatch(
            pairs, seeds=[11, 12, 13, 14], catalog_path=str(CATALOG)
        )
        try:
            runs.append(play(engine, 300))
        finally:
            engine.close()
    first, second = runs
    assert len(first) == len(second)
    for a, b in zip(first, second):
        assert a.keys() == b.keys()
        assert all(torch.equal(a[k], b[k]) for k in a)
    assert first[-1]["errors"].tolist() == [0] * len(pairs)


def test_games_play_to_the_end(cuda):
    from mtgai.rules.training import GpuTrainingBatch

    engine = GpuTrainingBatch(
        [[MONO, TWO]] * 2, seeds=[21, 22], catalog_path=str(CATALOG)
    )
    try:
        last = play(engine, 1500)[-1]
    finally:
        engine.close()
    assert last["status"].tolist() == [2, 2]
    assert last["errors"].tolist() == [0, 0]
    rewards = last["rewards"]
    assert bool(((rewards.sum(dim=1) == 0) & (rewards.abs().sum(dim=1) == 2)).all())


def test_observation_shapes(cuda):
    from mtgai.rules.training import GpuTrainingBatch

    engine = GpuTrainingBatch(
        [[MONO, TWO]] * 2, seeds=[5, 6], catalog_path=str(CATALOG)
    )
    try:
        frame = engine.observe()
    finally:
        engine.close()
    games = 2
    assert frame["features"].shape[:1] == (games,)
    assert frame["candidate_mask"].shape[0] == games
    assert frame["candidate_features"].shape[:2] == frame["candidate_mask"].shape
    assert frame["status"].tolist() == [1, 1]
