# mtg-gpu-engine-training

A GPU rules engine and self-play learner for Magic: The Gathering Limited
(Sealed and Draft), currently for one set, Reality Fracture (FRA).

## This is an experiment in LLM-driven coding

This project is an experiment in doing serious software work almost entirely
through LLM coding agents. The results so far are heavy slop, and I am in the
phase of practicing cleaning it up. Do not treat anything here as a model of
good practice. It runs, but it is not a finished or supported tool.

This README, including this section saying that it is all slop, was also
written by an AI.

## What it does

- **Rules engine** (`mtgai/rules`). Games run as CUDA kernels, many at once,
  with the whole game state in GPU memory. Card behaviour is declared per card
  in `mtgai/rules/card_definitions/` and compiled into effect programs. The
  engine covers the cards in `cards/fra.json`; decisions it cannot offer yet
  end that game as an engine error rather than a result.
- **Learner** (`mtgai/learner`). Two transformer policies trained by self-play,
  following the Ataraxos (Stratego) training method: a setup policy that
  drafts and builds decks, and a gameplay policy that makes every in-game
  decision. Each window builds new decks, plays 64 games side by side on the
  GPU, then updates both policies.
- **CUDA toolchain** (`mtgai/cuda`). Compiles CUDA source with the NVRTC
  library inside PyTorch, caches the binaries, and launches kernels on
  PyTorch's stream. The same kernels also compile as C++ for the CPU, where
  each GPU thread runs as a fiber; that plays one game at a time, without a
  GPU.
- **Sealed play** (`mtgai/play`). Play a Sealed game in the terminal against
  a bot that uses trained gameplay weights. The bot builds its deck with a
  fixed rule that scores every color pair and splash its pool can support.

## Requirements

- Linux with an NVIDIA GPU. Development uses an RTX 4090 (sm_89).
- Python 3.12 or newer, and a CUDA build of PyTorch 2.6 or newer (the engine
  compiles with the NVRTC that the PyTorch CUDA wheels ship).
- About 4 GB of RAM for the first compile, and 6–7 GB of GPU memory for training
  with the default sizes.

```sh
python -m venv .venv
. .venv/bin/activate
pip install torch --index-url https://download.pytorch.org/whl/cu124
pip install -e ".[dev]"
```

## Training

```sh
mtg-run start runs/main --from FILE   # start; waits for the first finished window
mtg-run status runs/main              # running?, latest window and checkpoint
mtg-run stop runs/main                # finish the window, checkpoint, exit
mtg-run start runs/main               # continue from the newest checkpoint
```

`start` refuses when the GPU lacks about 8 GiB free, and returns once games
have run and both policies have updated. `stop` returns once the process has
exited and freed the GPU. Nothing restarts on its own. Each start begins new
games from the newest checkpoint's learned state (weights, optimizer state,
counters), so a stop loses at most the window in progress. Without `--from`,
a new run directory needs a checkpoint or learned-state file to start from;
`mtg-train runs/first --windows 1000` trains from scratch in the foreground.

The first run compiles the engine and the policy kernels, which takes about
five minutes; later runs load them from the cache. Each window appends a line
to `windows.jsonl` with phase timings, decisions per second, game results and
peak GPU memory. `--learned-state FILE` starts new games and decks from the
weights, optimizer state and counters of another checkpoint.

Local data (compiled kernels, caches, checkpoints you choose to keep there)
lives under `$MTGAI_DATA`, or `.local/` in the repository when it is unset.

## Playing

```sh
python -m mtgai.play.sealed WEIGHTS --device cpu [--seed N] [--seat 0|1]
```

`WEIGHTS` is a training checkpoint (its averaged gameplay weights are used)
or a file holding gameplay weights. You get a Sealed pool, can take
the deck the bot's rule builds from it or list your own card IDs, then play
by choosing numbered options. The CPU engine needs g++ and compiles in about
a minute the first time; a game takes a few minutes. `--device cuda` plays
on the GPU instead.

## Tests

```sh
pytest
```

Tests that need a GPU skip without one; the CPU engine tests need g++. The first GPU test run compiles the
engine (a few minutes); after that the whole suite takes one to two minutes.

## Working on the engine

`MTGAI_RULES_BUILD=split` compiles the engine as about forty separate objects,
so editing one service recompiles only that object (under a second, against
five minutes for the optimized build). Training uses the default `combined`
build; `tests/test_rules_split_build.py` checks that both builds play the
same games.

## Layout

- `cards/` – card data (names, costs, types, rules text, Arena card IDs) and
  booster collation.
- `mtgai/rules/` – engine state layout, card definitions, CUDA sources and
  the Python side of the GPU game batch and policy interface.
- `mtgai/learner/` – models, deck building, history, losses and the trainer.
- `mtgai/cuda/` – compiler, cache, kernel launcher and the CPU runtime.
- `mtgai/play/` – the Sealed deck-building rule and the terminal game.
- `tools/content_gate.py` – the check that keeps private data and binaries out
  of this repository; it runs in pre-commit and CI.

## Licence

MIT; see [LICENSE](LICENSE). This covers the code in this repository, not
Wizards of the Coast's card names and rules text.

## Unofficial Fan Content

mtg-gpu-engine-training is unofficial Fan Content permitted under the Fan
Content Policy. Not approved/endorsed by Wizards. Portions of the materials
used are property of Wizards of the Coast. ©Wizards of the Coast LLC.
