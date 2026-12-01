"""Train from the command line.

    python -m mtgai.learner OUTPUT --windows 1000 [--learned-state FILE]
    python -m mtgai.learner OUTPUT --windows 1000 --resume OUTPUT/checkpoint-N.pt

``--learned-state`` starts fresh games and decks from trained weights, Adam,
EMA, schedule counters and RNG. ``--resume`` continues a run exactly. Creating
the ``--stop-file`` ends the run after the current window, with a checkpoint.
"""

import argparse
from pathlib import Path

from mtgai.learner.trainer import Trainer


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("output", type=Path)
    parser.add_argument("--windows", type=int, required=True)
    start = parser.add_mutually_exclusive_group()
    start.add_argument("--learned-state", type=Path)
    start.add_argument("--resume", type=Path)
    parser.add_argument("--checkpoint-every", type=int, default=2000)
    parser.add_argument("--max-seconds", type=float)
    parser.add_argument("--stop-file", type=Path)
    args = parser.parse_args()
    trainer = Trainer(args.output)
    path = trainer.run(
        args.windows,
        checkpoint_every=args.checkpoint_every,
        max_seconds=args.max_seconds,
        stop=(lambda: args.stop_file.exists()) if args.stop_file else None,
        resume=args.resume,
        learned_state=args.learned_state,
    )
    print(path)


if __name__ == "__main__":
    main()
