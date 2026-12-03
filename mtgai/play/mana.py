"""A small model of mana development, used to score Sealed decks.

It tracks a player's own lands and mana sources over the first turns: which
land to play, which spells the visible board can pay for, and the few FRA
cards that make or fetch mana. It is not the rules engine. Combat, the
opponent and most card effects are ignored; the model only answers "how much
mana does this deck spend in its first turns".
"""

from collections import Counter
from dataclasses import dataclass, field
from functools import lru_cache
import re

COLORS = "WUBRGC"
BASICS = dict(zip((106526, 106528, 106530, 106532, 106534), "WUBRG"))
BASIC_LANDCYCLERS = frozenset((106237, 106272, 106276, 106304, 106354))
TOKEN_IDS = frozenset((106559, 106561, 106562, 106563, 106565))
# Spells that are themselves mana sources, with their printed costs.
SOURCE_SPELL_COSTS = {
    106338: "{2}{G}",
    106339: "{G}",
    106419: "{3}",
    106443: "{1}{W}",
}
# Dual lands: colors, and the condition for entering untapped.
DUALS = {
    106420: ("RW", "walker"),
    106421: ("WU", "two_other"),
    106422: ("WU", "walker"),
    106423: ("BG", "walker"),
    106425: ("BR", "two_other"),
    106427: ("UR", "walker"),
    106428: ("RG", "walker"),
    106429: ("WB", "walker"),
    106430: ("GW", "two_other"),
    106431: ("RG", "two_other"),
    106434: ("UB", "two_other"),
    106435: ("BR", "walker"),
    106437: ("UB", "walker"),
    106438: ("GU", "walker"),
    106439: ("GW", "walker"),
}
# Other lands this model can play.
OTHER_LANDS = (106424, 106426, 106432, 106433, 106436, 106566)
ROOM_OF_REFUGE = 106433
HEARTWOOD_CREATORS = frozenset((106342, 106356))
BASIC_SEARCHERS = frozenset((106348, 106503))
EXPLORER = 106348  # Searches for one basic, which enters tapped.
FBLTHP = 106503  # Searches for X basics, into hand.
MEMORIAL = 106443


def payment_options(cost):
    """Ways to pay a printed cost: ``[(generic, (colored pips...)), ...]``.

    Accepts ``{2}{W/U}`` or the older ``o2o(W/U)``. Hybrid symbols give one
    alternative per half; X counts as zero (substitute a number for other X).
    """
    if not cost:
        return [(0, ())]
    cost = re.sub(
        r"\{o?([^}]+)\}",
        lambda m: "o(" + m[1] + ")" if "/" in m[1] else "o" + m[1],
        cost,
    )
    symbols = re.findall(r"o(\([^)]*\)|\d+|[WUBRGCXS])", cost)
    if "".join("o" + s for s in symbols) != cost:
        return []
    options = [(0, ())]
    for symbol in symbols:
        alternatives = []
        for choice in symbol.strip("()").split("/"):
            if choice.isdigit():
                alternatives.append((int(choice), ()))
            elif choice in COLORS:
                alternatives.append((0, (choice,)))
            elif choice == "X":
                alternatives.append((0, ()))
            else:
                return []
        options = [(g + h, p + q) for g, p in options for h, q in alternatives]
    return sorted(set(options))


@dataclass(frozen=True)
class Source:
    card: int
    outputs: tuple[str, ...]
    creature: bool = False
    restriction: str = "any"
    sacrifice: bool = False


def source_spec(card, chosen_color=None):
    """The mana a card makes by itself; tokens come only from their creators."""
    if card in BASICS:
        return Source(card, (BASICS[card],))
    if card in DUALS:
        return Source(card, tuple(DUALS[card][0]))
    if card in (106424, 106426):
        return Source(card, ("C",))
    if card == 106432:
        return Source(card, ("G",))
    if card == 106436:
        return Source(card, ("U",))
    if card == ROOM_OF_REFUGE:
        if not isinstance(chosen_color, str) or chosen_color not in tuple("WUBRG"):
            raise ValueError("Room of Refuge chooses one color as it enters")
        return Source(card, (chosen_color,))
    if card == 106338:
        return Source(card, ("G",), creature=True)
    if card == 106339:
        return Source(card, ("C",), creature=True, restriction="not_hand_spell")
    if card == 106419:
        return Source(card, tuple("WUBRG"))
    if card == MEMORIAL:
        return Source(card, tuple("WUBRG"), restriction="planeswalker")
    if card == 106559:
        return Source(card, ("G",), creature=True)
    if card == 106561:
        return Source(card, tuple("RG"))
    if card == 106562:
        return Source(card, tuple(c * 3 for c in "WUBRG"), sacrifice=True)
    if card in (106563, 106565):
        return Source(card, tuple("WUBRG"), creature=card == 106563, sacrifice=True)
    return None


def permitted(restriction, purpose):
    if restriction == "any":
        return True
    if restriction == "not_hand_spell":
        return purpose == "ability"
    if restriction == "planeswalker":
        return purpose == "planeswalker"
    if restriction == "noncreature":
        return purpose in ("noncreature", "planeswalker")
    raise ValueError("Unknown mana restriction")


def payment_plan(generic, pips, sources, floating=(), purpose="hand_spell"):
    """Which sources pay a cost, or None. Each source makes one of its outputs.

    Returns the indices of the sources used and the floating mana left.
    """
    if generic < 0 or any(c not in COLORS for c in pips):
        raise ValueError("Invalid cost")
    capacity = sum(
        max(map(len, source.outputs), default=0)
        for source in sources
        if permitted(source.restriction, purpose)
    ) + sum(permitted(tag, purpose) for _, tag in floating)
    if generic + len(pips) > capacity:
        return None

    @lru_cache(maxsize=None)
    def solve(remaining, generic_left, available, pool):
        if not remaining and not generic_left:
            return 0, pool
        required = remaining[0] if remaining else None
        next_pips = remaining[1:] if remaining else remaining
        next_generic = generic_left if remaining else generic_left - 1
        for index, (color, restriction) in enumerate(pool):
            if permitted(restriction, purpose) and (
                required is None or color == required
            ):
                answer = solve(
                    next_pips,
                    next_generic,
                    available,
                    pool[:index] + pool[index + 1 :],
                )
                if answer is not None:
                    return answer
        for index, source in enumerate(sources):
            bit = 1 << index
            if not available & bit or not permitted(source.restriction, purpose):
                continue
            for output in source.outputs:
                for position, color in enumerate(output):
                    if required is not None and color != required:
                        continue
                    extra = output[:position] + output[position + 1 :]
                    new_pool = tuple(
                        sorted(pool + tuple((c, source.restriction) for c in extra))
                    )
                    answer = solve(next_pips, next_generic, available ^ bit, new_pool)
                    if answer is not None:
                        used, rest = answer
                        return used | bit, rest
        return None

    answer = solve(tuple(sorted(pips)), generic, (1 << len(sources)) - 1, floating)
    if answer is None:
        return None
    used, pool = answer
    return tuple(i for i in range(len(sources)) if used & (1 << i)), pool


@dataclass
class Permanent:
    card: int
    entered: int
    source: Source | None
    tapped: bool = False
    land: bool = False
    planeswalker: bool = False


@dataclass
class Board:
    """One player's hand, library and mana permanents during the first turns."""

    turn: int = 1
    hand: Counter = field(default_factory=Counter)
    library: Counter = field(default_factory=Counter)
    graveyard: Counter = field(default_factory=Counter)
    token_deaths: Counter = field(default_factory=Counter)
    permanents: list[Permanent] = field(default_factory=list)
    floating: tuple = ()
    land_played: bool = False

    def next_turn(self):
        self.turn += 1
        self.land_played = False
        self.floating = ()
        for permanent in self.permanents:
            permanent.tapped = False

    def ready(self):
        return [
            p
            for p in self.permanents
            if p.source is not None
            and not p.tapped
            and (not p.source.creature or p.entered < self.turn)
        ]

    def pay(self, generic, pips=(), purpose="hand_spell"):
        ready = self.ready()
        plan = payment_plan(
            generic, pips, tuple(p.source for p in ready), self.floating, purpose
        )
        if plan is None:
            return False
        indices, self.floating = plan
        for index in indices:
            permanent = ready[index]
            if permanent.source.sacrifice:
                self.permanents.remove(permanent)
                if permanent.card in TOKEN_IDS:
                    self.token_deaths[permanent.card] += 1
                else:
                    self.graveyard[permanent.card] += 1
            else:
                permanent.tapped = True
        return True

    def play_land(self, card, chosen_color=None):
        if self.land_played or self.hand[card] <= 0:
            raise ValueError("No legal land drop")
        if card not in BASICS and card not in DUALS and card not in OTHER_LANDS:
            raise ValueError("Not a land this model plays")
        spec = source_spec(card, chosen_color)
        condition = DUALS.get(card, (None, None))[1]
        tapped = card in (106432, ROOM_OF_REFUGE, 106436)
        if condition == "two_other":
            tapped = sum(p.land for p in self.permanents) < 2
        if condition == "walker":
            tapped = not any(p.planeswalker for p in self.permanents)
        self.hand[card] -= 1
        self.land_played = True
        self.permanents.append(Permanent(card, self.turn, spec, tapped, land=True))

    def cast_source(self, card):
        """Cast a spell that is itself a mana source, paying its printed cost."""
        if self.hand[card] <= 0 or card not in SOURCE_SPELL_COSTS:
            raise ValueError("Not a mana-source spell in hand")
        if card == MEMORIAL and any(p.card == card for p in self.permanents):
            # A second legendary Memorial would not add a source; decline.
            return False
        for generic, pips in payment_options(SOURCE_SPELL_COSTS[card]):
            if self.pay(generic, pips, "hand_spell"):
                self.hand[card] -= 1
                self.permanents.append(Permanent(card, self.turn, source_spec(card)))
                return True
        return False

    def basic_landcycle(self, card, target):
        if card not in BASIC_LANDCYCLERS or self.hand[card] <= 0:
            raise ValueError("No basic landcycler in hand")
        if target not in BASICS or self.library[target] <= 0:
            return False
        if not self.pay(2, purpose="ability"):
            return False
        self.hand[card] -= 1
        self.graveyard[card] += 1
        self.library[target] -= 1
        self.hand[target] += 1
        return True


@dataclass(frozen=True)
class Visible:
    turn: int
    hand: tuple[tuple[int, int], ...]
    lands: int
    planeswalker: bool


@dataclass(frozen=True)
class VisibleDemand:
    resources: Visible
    ready_sources: tuple
    floating: tuple
    # (copies, payment options, purpose) for each spell in hand.
    hand_costs: tuple


def observe(board):
    """What the player can see; never the library order."""
    return Visible(
        board.turn,
        tuple(sorted((c, n) for c, n in board.hand.items() if n > 0)),
        sum(p.land for p in board.permanents),
        any(p.planeswalker for p in board.permanents),
    )


def entry_tapped(visible, card):
    condition = DUALS.get(card, (None, None))[1]
    if condition == "walker":
        return not visible.planeswalker
    if condition == "two_other":
        return visible.lands < 2
    return card in (106432, ROOM_OF_REFUGE, 106436)


def draw(board, rng, *, land_cards=None):
    """Draw a uniformly random remaining card.

    Spells are ordered before lands for the draw, so two decks with the same
    spells see the same spells on the same seed.
    """
    total = sum(board.library.values())
    if not total:
        return None
    selected = rng.randrange(total)
    order = (
        sorted(board.library)
        if land_cards is None
        else sorted(board.library, key=lambda c: (c in land_cards, c))
    )
    for card in order:
        count = board.library[card]
        if selected < count:
            board.library[card] -= 1
            board.hand[card] += 1
            return card
        selected -= count
    raise AssertionError("Invalid library counts")


def next_turn(board, rng, *, land_cards=None):
    """Untap, then draw."""
    board.next_turn()
    return draw(board, rng, land_cards=land_cards)


def cast_mana_spell(board, card, cards, *, basic_targets=(), x_value=2):
    """Cast a spell that makes or finds mana; returns whether it was cast."""
    if card not in set(SOURCE_SPELL_COSTS) | HEARTWOOD_CREATORS | BASIC_SEARCHERS:
        raise ValueError("Not a mana spell this model handles")
    fact = cards[card]
    if fact.role != "draft" or "Land" in fact.types or board.hand[card] <= 0:
        raise ValueError("Not a spell in hand")
    choices = fact.payments(x_value)
    targets = tuple(basic_targets)
    maximum = 1 if card == EXPLORER else x_value if card == FBLTHP else 0
    if len(targets) > maximum or len(set(targets)) != len(targets):
        raise ValueError("Too many or repeated basic land targets")
    if any(c not in BASICS or board.library[c] <= 0 for c in targets):
        raise ValueError("Basic land target not in the library")
    if card in SOURCE_SPELL_COSTS:
        return board.cast_source(card)
    if "Legendary" in fact.types and any(p.card == card for p in board.permanents):
        return False
    if not any(board.pay(g, p, fact.purpose) for g, p in choices):
        return False
    board.hand[card] -= 1
    if "Sorcery" in fact.types or "Instant" in fact.types:
        board.graveyard[card] += 1
    else:
        board.permanents.append(Permanent(card, board.turn, source_spec(card)))
    if card in HEARTWOOD_CREATORS:
        board.permanents.append(Permanent(106561, board.turn, source_spec(106561)))
    for target in targets:
        board.library[target] -= 1
        if card == EXPLORER:
            board.permanents.append(
                Permanent(
                    target, board.turn, source_spec(target), tapped=True, land=True
                )
            )
        else:
            board.hand[target] += 1
    return True
