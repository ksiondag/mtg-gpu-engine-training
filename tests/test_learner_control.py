"""The start/stop command's bookkeeping (no GPU)."""

import os
import subprocess

from mtgai.learner import control


def test_newest_checkpoint_orders_by_iteration(tmp_path):
    for n in (9, 100, 25):
        (tmp_path / f"checkpoint-{n}.pt").write_bytes(b"")
    assert control.newest_checkpoint(tmp_path).name == "checkpoint-100.pt"


def test_pruning_keeps_the_newest_and_milestones(tmp_path):
    for n in (1000, 2000, 2050, 2100, 2150, 2200):
        (tmp_path / f"checkpoint-{n}.pt").write_bytes(b"")
    control.prune_checkpoints(tmp_path, keep=3, every=2000)
    kept = sorted(p.name for p in tmp_path.glob("checkpoint-*.pt"))
    assert kept == [
        "checkpoint-2000.pt",
        "checkpoint-2100.pt",
        "checkpoint-2150.pt",
        "checkpoint-2200.pt",
    ]


def test_a_finished_process_is_not_running(tmp_path):
    process = subprocess.Popen(["true"])
    process.wait()
    assert not control.alive(process.pid)
    assert control.alive(os.getpid())
    (tmp_path / "control").mkdir()
    (tmp_path / "control" / "state.json").write_text(f'{{"pid": {process.pid}}}')
    assert control.running(tmp_path) is None
