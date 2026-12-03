"""Play a Sealed game against the bot, in the terminal.

    python -m mtgai.play.sealed WEIGHTS [--seed N] [--device cpu|cuda]

Each player opens six boosters. The bot builds its deck with the fixed rule
in :mod:`mtgai.play.sealed_deck`; you can do the same, or pick your own 40
cards. The game runs in the rules engine (on the CPU by default) and the bot
makes its decisions with the gameplay network from ``WEIGHTS``, a file with
``gameplay`` network weights (state dict).

Every decision shows the board as the deciding player sees it and the legal
choices; you answer with a choice number. Hidden cards stay hidden.
"""

import argparse
from collections import Counter
import sys

import torch

from mtgai.cards import load_set
from mtgai.learner.boosters import boosters
from mtgai.learner.catalog import catalog
from mtgai.learner.frames import model_inputs
from mtgai.learner.models import ModelConfig, PolicyValue
from mtgai.play.sealed_deck import best_deck
from mtgai.rules import policy_schema as p
from mtgai.rules.training import CATALOG, GpuTrainingBatch

FAMILIES = {value: name.lower() for name, value in p.FAMILY.items()}
MODES = {value: name.lower() for name, value in p.MODE.items()}
ZONES = {
    1: "library",
    2: "hand",
    3: "battlefield",
    4: "graveyard",
    5: "stack",
    6: "exile",
}
PHASES = (
    "first main",
    "second main",
    "after attacks",
    "combat damage",
    "beginning of combat",
    "declare attackers",
    "declare blockers",
    "after blocks",
    "end of combat",
    "upkeep",
    "end step",
    "cleanup",
    "draw step",
    "first-strike damage",
)
SEALED = 0  # Context word 15: 0 Sealed, 1 Draft.


def card_name(cards, printing):
    if not printing:
        return "-"
    card = cards.card(printing) if hasattr(cards, "card") else None
    return card.name if card is not None else str(printing)


def gameplay_weights(path):
    """Gameplay weights from a training checkpoint or a bare weights file.

    A checkpoint's averaged (EMA) weights are preferred over the latest ones.
    """
    state = torch.load(path, map_location="cpu", weights_only=False)
    if "gameplay_ema" in state:
        return state["gameplay_ema"]["model"]
    return state.get("gameplay", state)


class Bot:
    def __init__(self, weights, *, device="cpu", seed=0):
        self.model = PolicyValue(
            catalog(), config=ModelConfig(384, 8, 8), precision="float32"
        )
        self.model.load_state_dict(gameplay_weights(weights))
        self.model.eval().to(device)
        self.generator = torch.Generator(device=device).manual_seed(seed)

    def choose(self, frame):
        with torch.no_grad():
            frame = dict(frame, context=frame["context"].clone())
            frame["context"][:, 15] = SEALED
            out = self.model(**model_inputs(frame))
            weights = out["log_probs"].exp() * frame["candidate_mask"]
            return int(torch.multinomial(weights[0], 1, generator=self.generator))


def describe_board(frame, cards):
    """The deciding player's view: visible cards by zone, and the context."""
    c = frame["context"][0].tolist()
    lines = [
        f"Turn {int(c[1])}, {PHASES[int(c[0])] if 0 <= c[0] < len(PHASES) else int(c[0])}."
        f"  Life: you {int(c[2])}, opponent {int(c[3])}."
        f"  Hands: you {int(c[4])}, opponent {int(c[5])}."
        f"  Libraries: {int(c[6])} / {int(c[7])}.  Stack: {int(c[14])}."
    ]
    mana = [int(v) for v in c[8:14]]
    if any(mana):
        lines.append(
            "  Mana pool: " + " ".join(f"{n}{s}" for n, s in zip(mana, "WUBRGC") if n)
        )
    groups = {}
    tokens = frame["cards"][0].tolist()
    features = frame["features"][0].tolist()
    for index, (printing, f) in enumerate(zip(tokens, features), 1):
        if not printing or not frame["token_mask"][0, index - 1]:
            continue
        side = "Opponent" if f[0] else "You"
        zone = ZONES.get(int(f[1]), f"zone {int(f[1])}")
        text = f"[{index}] {card_name(cards, printing)}"
        if f[11]:
            text += f" {int(f[4])}/{int(f[5])}"
        if f[6]:
            text += f" loyalty {int(f[6])}"
        if f[2]:
            text += " (tapped)"
        if f[3]:
            text += f" damage {int(f[3])}"
        if f[7] or f[8]:
            text += f" counters +{int(f[7])}/-{int(f[8])}"
        if f[9]:
            text += " (summoning sick)"
        groups.setdefault((side, zone), []).append(text)
    for (side, zone), items in sorted(groups.items()):
        lines.append(f"  {side} {zone}: " + ", ".join(items))
    return "\n".join(lines)


def describe_choices(frame, cards):
    lines = []
    mask = frame["candidate_mask"][0].tolist()
    features = frame["candidate_features"][0].tolist()
    printing = frame["candidate_cards"][0].tolist()
    for index, legal in enumerate(mask):
        if not legal:
            continue
        f = features[index]
        family = FAMILIES.get(int(f[0]), f"family {int(f[0])}")
        text = f"{index:3d}: {family}"
        if printing[index]:
            text += " " + card_name(cards, printing[index])
        if f[2]:
            text += f" -> [{int(f[2])}]"
        extra = [int(v) for v in f[4:16] if v]
        if extra:
            text += f"  {extra}"
        lines.append(text)
    mode = MODES.get(int(features[0][3]) if features else 0, "")
    return mode, lines


def ask(frame, cards):
    print()
    print(describe_board(frame, cards))
    mode, lines = describe_choices(frame, cards)
    print(f"Your decision ({mode}):")
    print("\n".join(lines))
    legal = {int(line.split(":")[0]) for line in lines}
    while True:
        answer = input("choice> ").strip()
        if answer in ("q", "quit"):
            raise SystemExit("Game abandoned")
        if answer.isdigit() and int(answer) in legal:
            return int(answer)
        print("Enter one of the numbers above, or q to quit.")


def show_pool(pool, cards):
    counts = Counter(pool)
    for printing in sorted(counts, key=lambda x: card_name(cards, x)):
        card = cards.card(printing)
        print(
            f"  {printing}  {counts[printing]}x {card.name}  {card.mana_cost}  {card.types}"
        )


def player_deck(pool, cards, *, seed):
    print("\nYour Sealed pool:")
    show_pool(pool, cards)
    answer = input(
        "\nBuild your deck with the bot's rule (Enter), or type 40+ card IDs separated by spaces: "
    ).strip()
    if not answer:
        deck = best_deck(pool, seed=seed)
        print(f"Built a {deck['colors']} deck (score {deck['score']:.1f}).")
        return deck
    main = [int(x) for x in answer.split()]
    basics = {c.arena_id for c in cards.cards.values() if c.role == "basic"}
    available = Counter(pool)
    used = Counter(c for c in main if c not in basics)
    if len(main) < 40 or any(n > available[c] for c, n in used.items()):
        raise SystemExit("A deck needs 40+ cards from your pool, plus any basics")
    return dict(main=main, sideboard=sorted((available - used).elements()))


def play(weights, *, seed=0, device="cpu", human=0):
    cards = load_set("FRA")
    pools = [boosters().sealed_pool(seed * 2 + seat)[0] for seat in range(2)]
    print("The bot is building its deck...")
    decks = [None, None]
    decks[1 - human] = best_deck(pools[1 - human], seed=seed)
    print(f"The bot plays {decks[1 - human]['colors']}.")
    decks[human] = player_deck(pools[human], cards, seed=seed)
    bot = Bot(weights, device=device, seed=seed)
    engine = GpuTrainingBatch(
        [[decks[0]["main"], decks[1]["main"]]],
        seeds=[seed],
        catalog_path=str(CATALOG),
        device=device,
        unused_pools=[[decks[0]["sideboard"], decks[1]["sideboard"]]],
    )
    try:
        while True:
            frame = engine.observe()
            status = int(frame["status"][0])
            if status == 2:
                reward = frame["rewards"][0, human].item()
                print(
                    "\nYou win!"
                    if reward > 0
                    else "\nYou lose."
                    if reward < 0
                    else "\nDraw."
                )
                return reward
            if status == 3:
                print(
                    f"\nThe engine stopped this game (error {int(frame['errors'][0])})."
                )
                return None
            if status == 1:
                seat = int(frame["seats"][0])
                choice = ask(frame, cards) if seat == human else bot.choose(frame)
                selected = torch.tensor([choice], dtype=torch.int64, device=device)
                engine.step_selected(selected, frame["status"] == 1)
            engine.advance(256)
    finally:
        engine.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("weights")
    parser.add_argument("--seed", type=int, default=0)
    parser.add_argument("--device", default="cpu")
    parser.add_argument("--seat", type=int, choices=(0, 1), default=0)
    args = parser.parse_args()
    try:
        play(args.weights, seed=args.seed, device=args.device, human=args.seat)
    except (EOFError, KeyboardInterrupt):
        sys.exit(1)


if __name__ == "__main__":
    main()
