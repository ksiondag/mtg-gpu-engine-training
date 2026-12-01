"""Start, stop and check a training run, waiting until each step has happened.

    mtg-run start RUN [--from FILE]   start, wait for the first finished window
    mtg-run stop RUN                  finish the current window, checkpoint, exit
    mtg-run status RUN                running or not, latest window and checkpoint

A run directory holds the trainer's output plus ``control/``: ``state.json``
(process id and launch time), ``events.jsonl`` (what the trainer reports) and
``log.txt`` (its output). Nothing restarts by itself; every start and stop is
an explicit command. A checkpoint is written every 50 windows and at every
stop; the newest three and every 2000th iteration are kept.

``start`` continues from the newest checkpoint in RUN, or from ``--from``
(any checkpoint or learned-state file) when RUN has none. Each start begins
fresh games and decks from that file's learned state (weights, Adam, EMA,
counters, RNG); the games that were running at the stop are not resumed.
It returns once the first window finishes, so the engine has compiled or
loaded, games run and both policies have updated. ``stop`` creates
``control/stop``; the trainer finishes its window, writes a checkpoint and
exits, and ``stop`` returns once the process is gone.
"""

import argparse
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import time

START_TIMEOUT = 1800
# Default-size training peaks near 6.5 GiB reserved plus the CUDA context.
REQUIRED_FREE_GIB = 8
STOP_TIMEOUT = 900
KEEP_LATEST = 3
KEEP_EVERY = 2000


def control(run):
    return Path(run) / "control"


def read_state(run):
    path = control(run) / "state.json"
    return json.loads(path.read_text()) if path.exists() else None


def alive(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    stat = Path(f"/proc/{pid}/stat")
    # A finished child that its parent has not reaped yet is not running.
    return not (stat.exists() and stat.read_text().split(")")[-1].split()[0] == "Z")


def running(run):
    state = read_state(run)
    if state and alive(state["pid"]):
        return state
    return None


def events(run, since=0):
    path = control(run) / "events.jsonl"
    if not path.exists():
        return []
    lines = path.read_text().splitlines()[since:]
    return [json.loads(line) for line in lines if line.strip()]


def checkpoint_iteration(path):
    try:
        return int(Path(path).stem.split("-")[1])
    except (IndexError, ValueError):
        return -1


def newest_checkpoint(run):
    paths = sorted(Path(run).glob("checkpoint-*.pt"), key=checkpoint_iteration)
    return paths[-1] if paths else None


def log_tail(run, lines=20):
    path = control(run) / "log.txt"
    if not path.exists():
        return ""
    return "\n".join(path.read_text(errors="replace").splitlines()[-lines:])


def describe_window(report):
    games = report["games"]
    return (
        f"window {report['iteration']}: {report['seconds']:.0f} s, "
        f"{report['decisions_per_second']:.0f} decisions/s, "
        f"{games['completed']} games completed, {games['failed']} failed, "
        f"peak GPU {report['peak_gpu_reserved_bytes'] / 1024**3:.1f} GiB"
    )


def gpu_memory():
    """(free GiB, other processes using the GPU), or None without nvidia-smi."""
    try:
        free = subprocess.run(
            ["nvidia-smi", "--query-gpu=memory.free", "--format=csv,noheader,nounits"],
            capture_output=True,
            text=True,
            timeout=30,
        )
        users = subprocess.run(
            [
                "nvidia-smi",
                "--query-compute-apps=pid,process_name,used_memory",
                "--format=csv,noheader",
            ],
            capture_output=True,
            text=True,
            timeout=30,
        )
    except (OSError, subprocess.TimeoutExpired):
        return None
    if free.returncode or users.returncode:
        return None
    return int(free.stdout.split()[0]) / 1024, users.stdout.strip().splitlines()


def start(run, source=None, timeout=START_TIMEOUT, required_gib=REQUIRED_FREE_GIB):
    run = Path(run).resolve()
    if running(run):
        raise SystemExit(f"Already running (pid {read_state(run)['pid']})")
    memory = gpu_memory()
    if memory is not None and memory[0] < required_gib:
        raise SystemExit(
            f"Only {memory[0]:.1f} GiB of GPU memory is free; training needs about "
            f"{required_gib} GiB. GPU users:\n  " + "\n  ".join(memory[1])
        )
    origin = newest_checkpoint(run) or source
    if origin is None:
        raise SystemExit("No checkpoint in the run; pass --from FILE")
    directory = control(run)
    directory.mkdir(parents=True, exist_ok=True)
    (directory / "stop").unlink(missing_ok=True)
    seen = len(events(run))
    log = (directory / "log.txt").open("a")
    log.write(f"\n=== start {time.strftime('%Y-%m-%d %H:%M:%S')} from {origin}\n")
    log.flush()
    from mtgai import paths

    environment = dict(os.environ)
    environment["PYTHONPATH"] = os.pathsep.join(
        part for part in (str(paths.REPOSITORY), environment.get("PYTHONPATH")) if part
    )
    process = subprocess.Popen(
        [
            sys.executable,
            "-m",
            "mtgai.learner.control",
            "_child",
            str(run),
            str(origin),
        ],
        env=environment,
        stdout=log,
        stderr=subprocess.STDOUT,
        stdin=subprocess.DEVNULL,
        start_new_session=True,
    )
    (directory / "state.json").write_text(
        json.dumps(dict(pid=process.pid, started=time.time(), origin=str(origin)))
    )
    print(f"Started pid {process.pid} from {origin}; waiting for the first window")
    began = time.monotonic()
    announced = set()
    while time.monotonic() - began < timeout:
        if process.poll() is not None:
            print(log_tail(run))
            raise SystemExit(
                f"Training exited during startup (code {process.returncode})"
            )
        for event in events(run, seen):
            seen += 1
            name = event["event"]
            if name == "ready" and name not in announced:
                announced.add(name)
                print(f"  games running after {time.monotonic() - began:.0f} s")
            elif name == "window":
                print(f"  {describe_window(event['value'])}")
                print(f"Started cleanly in {time.monotonic() - began:.0f} s")
                return
        time.sleep(2)
    raise SystemExit(
        f"No finished window after {timeout} s; still starting? See {directory / 'log.txt'}"
    )


def stop(run, timeout=STOP_TIMEOUT):
    run = Path(run).resolve()
    state = running(run)
    if not state:
        print("Not running")
        report_failure(run)
        return
    (control(run) / "stop").touch()
    print(f"Stopping pid {state['pid']} after its current window")
    began = time.monotonic()
    while alive(state["pid"]):
        if time.monotonic() - began > timeout:
            raise SystemExit(
                f"Still running after {timeout} s; check {control(run) / 'log.txt'}"
            )
        time.sleep(2)
    checkpoint = newest_checkpoint(run)
    print(
        f"Stopped in {time.monotonic() - began:.0f} s; latest checkpoint {checkpoint}"
    )
    if gpu_holder(state["pid"]):
        print("Warning: the process still appears in nvidia-smi")


def report_failure(run):
    """Say so when the last run ended without its normal ``stopped`` event."""
    recorded = events(run)
    if recorded and recorded[-1]["event"] != "stopped":
        error = [line for line in log_tail(run, 40).splitlines() if "Error" in line]
        print(
            "The last run ended without stopping cleanly: "
            + (error[-1] if error else "see log.txt")
        )
        print("Training from it starts at its latest checkpoint, if any.")


def gpu_holder(pid):
    try:
        result = subprocess.run(
            ["nvidia-smi", "--query-compute-apps=pid", "--format=csv,noheader"],
            capture_output=True,
            text=True,
            timeout=30,
        )
    except (OSError, subprocess.TimeoutExpired):
        return False
    return str(pid) in result.stdout.split()


def status(run):
    run = Path(run).resolve()
    state = running(run)
    print(f"Running (pid {state['pid']})" if state else "Not running")
    windows = [e for e in events(run) if e["event"] == "window"]
    if windows:
        print("Latest " + describe_window(windows[-1]["value"]))
    print(f"Latest checkpoint: {newest_checkpoint(run)}")
    if not state:
        report_failure(run)


def prune_checkpoints(run, keep=KEEP_LATEST, every=KEEP_EVERY):
    """Keep the newest few checkpoints and every ``every``-th iteration."""
    paths = sorted(Path(run).glob("checkpoint-*.pt"), key=checkpoint_iteration)
    for path in paths[:-keep]:
        if checkpoint_iteration(path) % every:
            path.unlink()


def child(run, origin):
    """The training process itself; ``start`` launches it."""
    from mtgai.learner.trainer import Trainer

    run = Path(run)
    stream = (control(run) / "events.jsonl").open("a")

    def record(name, value):
        if name == "checkpoint":
            prune_checkpoints(run)
            value = str(value)
        elif name == "window":
            value = {k: v for k, v in value.items() if k != "counters"}
        stream.write(json.dumps(dict(event=name, at=time.time(), value=value)) + "\n")
        stream.flush()

    # SIGTERM behaves like ``stop``: finish the window, then checkpoint.
    signal.signal(signal.SIGTERM, lambda *_: (control(run) / "stop").touch())
    path = Trainer(run).run(
        None,
        checkpoint_every=50,
        stop=(control(run) / "stop").exists,
        events=record,
        learned_state=origin,
    )
    record("stopped", str(path))


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    commands = parser.add_subparsers(dest="command", required=True)
    begin = commands.add_parser("start")
    begin.add_argument("run", type=Path)
    begin.add_argument("--from", dest="source", type=Path)
    begin.add_argument("--timeout", type=float, default=START_TIMEOUT)
    begin.add_argument("--required-gib", type=float, default=REQUIRED_FREE_GIB)
    end = commands.add_parser("stop")
    end.add_argument("run", type=Path)
    end.add_argument("--timeout", type=float, default=STOP_TIMEOUT)
    show = commands.add_parser("status")
    show.add_argument("run", type=Path)
    inner = commands.add_parser("_child")
    inner.add_argument("run", type=Path)
    inner.add_argument("origin", type=Path)
    args = parser.parse_args()
    if args.command == "start":
        start(args.run, args.source, args.timeout, args.required_gib)
    elif args.command == "stop":
        stop(args.run, args.timeout)
    elif args.command == "status":
        status(args.run)
    else:
        child(args.run, args.origin)


if __name__ == "__main__":
    main()
