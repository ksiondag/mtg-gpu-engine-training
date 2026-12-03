"""Build a Sealed deck by a fixed rule: the colors and cards that spend the most mana.

A *route* is the set of colors a deck uses (one of 31). Any nonland card that
can be paid for within those colors may be played, including hybrid and
colorless cards, and every route color must be needed by some spell. Pool
nonbasic lands are playable.

For one pool and route, the builder proposes spell packages from a few
mana-cost profiles over smaller color cores, adds lands (16, 17 or 18), and
scores each deck by the mana it spends on spells in turns one to eight,
averaged over simulated draws, half on the play and half on the draw. It
then tries swapping basics. ``best_deck`` tries every route the pool allows
and keeps the highest-scoring deck. The score knows nothing about card
quality, synergy or combat; it only makes a deck that curves out and casts
its spells.
"""

from collections import Counter
from dataclasses import dataclass
from functools import cache, lru_cache
from itertools import combinations
import random

from mtgai.cards import load_set
from mtgai.play.mana import (
    BASIC_LANDCYCLERS,
    BASIC_SEARCHERS,
    BASICS,
    DUALS,
    EXPLORER,
    FBLTHP,
    HEARTWOOD_CREATORS,
    OTHER_LANDS,
    ROOM_OF_REFUGE,
    SOURCE_SPELL_COSTS,
    Board,
    Permanent,
    VisibleDemand,
    cast_mana_spell,
    draw,
    entry_tapped,
    next_turn,
    observe,
    payment_options,
    payment_plan,
    permitted,
    source_spec,
)

COLORS = "WUBRG"
LAND_COUNTS = (16, 17, 18)
DECK_SIZE = 40
HORIZON = 8
BASIC_BY_COLOR = {color: card for card, color in BASICS.items()}
MANA_SPELLS = frozenset(SOURCE_SPELL_COSTS) | HEARTWOOD_CREATORS | BASIC_SEARCHERS
PLAYABLE_LANDS = frozenset(BASICS) | frozenset(DUALS) | frozenset(OTHER_LANDS)
SUPPLY_COLORS = "WUBRGC"
# Shares of the spells at mana cost 1..6+. They only seed candidate packages;
# the simulated score decides which package and land count win.
PROFILES = dict(
    low=(0.10, 0.36, 0.26, 0.14, 0.09, 0.05),
    middle=(0.05, 0.30, 0.25, 0.20, 0.12, 0.08),
    high=(0.04, 0.22, 0.24, 0.22, 0.16, 0.12),
)


@dataclass(frozen=True)
class CardFacts:
    card: int
    role: str
    types: str
    mana_cost: str

    @property
    def purpose(self):
        if "Planeswalker" in self.types:
            return "planeswalker"
        if "Creature" in self.types:
            return "hand_spell"
        return "noncreature"

    def payments(self, x_value=2):
        """Ways to pay this card with X set to ``x_value``; None without a cost."""
        if not self.mana_cost or "Land" in self.types or self.role == "token":
            return None
        options = payment_options(self.mana_cost.replace("{X}", "{%d}" % x_value))
        return tuple((g, tuple(p)) for g, p in options) if options else None


@cache
def card_facts(code="FRA"):
    return {
        card.arena_id: CardFacts(card.arena_id, card.role, card.types, card.mana_cost)
        for card in load_set(code).cards.values()
    }


def route_colors(route):
    if type(route) is not int or not 1 <= route <= 31:
        raise ValueError("A route is a nonempty WUBRG mask")
    return "".join(c for i, c in enumerate(COLORS) if route & (1 << i))


def color_mask(pips):
    return sum(1 << COLORS.index(c) for c in set(pips) if c in COLORS)


@lru_cache(maxsize=None)
def options(card, x_value=0):
    return card_facts()[card].payments(x_value)


def castable_masks(card):
    """Color masks of the ways to pay a card at X=0."""
    return {color_mask(p) for _, p in options(card) or ()}


def eligible_spells(pool, route):
    """Pool nonland copies that can be paid for inside the route."""
    cards = card_facts()
    result = Counter()
    for card, copies in Counter(pool).items():
        fact = cards[card]
        if fact.role != "draft" or "Land" in fact.types:
            continue
        if any(not m & ~route for m in castable_masks(card)) and not any(
            "C" in p for _, p in options(card) or ()
        ):
            result[card] = copies
    return result


def requirement_mask(card, route):
    """Route colors that every in-route way to pay the card uses."""
    masks = [m for m in castable_masks(card) if not m & ~route]
    if not masks:
        return None
    required = route
    for mask in masks:
        required &= mask
    return required


def required_colors(spells, route):
    union = 0
    for card in set(spells):
        union |= requirement_mask(card, route)
    return union


def minimum_cost(card, mask):
    return min(g + len(p) for g, p in options(card) if not color_mask(p) & ~mask)


def minimum_pips(card, mask):
    return min(len(p) for g, p in options(card) if not color_mask(p) & ~mask)


# Simulation ---------------------------------------------------------------


def cast_spell(board, card):
    """Cast a spell, paying the largest X possible; returns the mana spent."""
    fact = card_facts()[card]
    has_x = "{X}" in fact.mana_cost
    capacity = sum(max(map(len, p.source.outputs)) for p in board.ready()) + len(
        board.floating
    )
    for x_value in range(capacity, -1, -1) if has_x else (0,):
        for generic, pips in options(card, x_value) or ():
            if board.pay(generic, pips, fact.purpose):
                board.hand[card] -= 1
                if "Instant" in fact.types or "Sorcery" in fact.types:
                    board.graveyard[card] += 1
                else:
                    board.permanents.append(
                        Permanent(
                            card,
                            board.turn,
                            None,
                            planeswalker="Planeswalker" in fact.types,
                        )
                    )
                return generic + len(pips)
    return 0


def basic_targets(board, maximum, weights):
    available = [c for c in BASICS if board.library[c] > 0]
    return tuple(sorted(available, key=lambda c: (-weights[BASICS[c]], c))[:maximum])


def cast_mana(board, card, weights):
    targets = ()
    if card in BASIC_SEARCHERS:
        targets = basic_targets(board, 1 if card == EXPLORER else 2, weights)
    for x_value in (2, 1, 0) if card == FBLTHP else (2,):
        chosen = targets[:x_value] if card == FBLTHP else targets
        payable = options(card, x_value) or ()
        cost = min(g + len(p) for g, p in payable) if payable else 0
        if cast_mana_spell(
            board, card, card_facts(), basic_targets=chosen, x_value=x_value
        ):
            return cost
    return 0


@lru_cache(maxsize=1 << 20)
def payable(generic, pips, ready, floating, purpose):
    return payment_plan(generic, pips, ready, floating, purpose) is not None


def choose_land(demand, priority):
    """The land to play: the one that makes the most hand spells payable.

    Ties go to the land that fills the most missing colors, then to untapped
    lands, then to the color the deck needs most.
    """
    state = demand.resources
    ready = demand.ready_sources
    floating = demand.floating
    supply = {}
    for _, _, purpose in demand.hand_costs:
        if purpose not in supply:
            usable = [s for s in ready if permitted(s.restriction, purpose)]
            supply[purpose] = {
                c: sum(any(c in out for out in s.outputs) for s in usable)
                for c in SUPPLY_COLORS
            }
    shortfalls = []
    for copies, payments, purpose in demand.hand_costs:
        have = supply[purpose]
        shortfalls.append(
            (
                copies,
                payments,
                purpose,
                [{c: p.count(c) - have[c] for c in SUPPLY_COLORS} for _, p in payments],
            )
        )
    candidates = []
    for card, _ in state.hand:
        if card not in PLAYABLE_LANDS:
            continue
        for chosen in tuple("WUBRG") if card == ROOM_OF_REFUGE else (None,):
            source = source_spec(card, chosen)
            tapped = entry_tapped(state, card)
            after_ready = (
                ready + (source,) if source is not None and not tapped else ready
            )
            colors = set("".join(source.outputs)) if source is not None else set()
            castable = 0
            missing_help = 0
            for copies, payments, purpose, gaps in shortfalls:
                if any(
                    payable(g, p, after_ready, floating, purpose) for g, p in payments
                ):
                    castable += copies
                before = min(sum(max(0, v) for v in gap.values()) for gap in gaps)
                after = min(
                    sum(max(0, v - (c in colors)) for c, v in gap.items())
                    for gap in gaps
                )
                missing_help += copies * (before - after)
            rank = min((priority.index(c) for c in colors), default=6)
            score = (castable, missing_help, not tapped, -rank, -card)
            candidates.append((score, card, chosen))
    if not candidates:
        return None
    _, card, chosen = max(candidates, key=lambda row: row[0])
    return card, chosen


def hand_demand(board):
    """Visible board and the costs of the spells in hand (X counted as 2)."""
    cards = card_facts()
    costs = []
    for card, copies in sorted(board.hand.items()):
        if copies <= 0 or "Land" in cards[card].types:
            continue
        payments = options(card, 2)
        if payments is not None:
            costs.append((copies, payments, cards[card].purpose))
    return VisibleDemand(
        observe(board),
        tuple(p.source for p in board.ready()),
        tuple(board.floating),
        tuple(costs),
    )


def land_drop(board, priority):
    if board.land_played:
        return
    action = choose_land(hand_demand(board), priority)
    if action is not None:
        board.play_land(*action)


def castable_now(board, card):
    fact = card_facts()[card]
    ready = tuple(p.source for p in board.ready())
    floating = tuple(board.floating)
    return any(
        payable(g, tuple(p), ready, floating, fact.purpose)
        for g, p in options(card, 0) or ()
    )


def play_trial(spells, lands, seed, *, on_play, horizon=HORIZON):
    """Mana spent on spells each turn, casting the most expensive spell first."""
    cards = card_facts()
    rng = random.Random(seed)
    board = Board(library=Counter(spells) + Counter(lands))
    land_cards = frozenset(c for c in board.library if "Land" in cards[c].types)
    weights = Counter()
    for card in spells:
        payments = options(card) or ()
        for _, pips in payments:
            for color in pips:
                weights[color] += 1 / len(payments)
    priority = "".join(sorted(COLORS, key=lambda c: (-weights[c], c))) + "C"
    for _ in range(7):
        draw(board, rng, land_cards=land_cards)
    spent = []
    for turn in range(1, horizon + 1):
        if turn > 1:
            next_turn(board, rng, land_cards=land_cards)
        elif not on_play:
            draw(board, rng, land_cards=land_cards)
        if not any(n > 0 and "Land" in cards[c].types for c, n in board.hand.items()):
            wanted = basic_targets(board, 1, weights)
            for card in sorted(BASIC_LANDCYCLERS):
                if (
                    board.hand[card] > 0
                    and wanted
                    and board.basic_landcycle(card, wanted[0])
                ):
                    break
        land_drop(board, priority)
        total = 0
        declined = set()
        while True:
            castable = [
                c
                for c, n in board.hand.items()
                if n > 0
                and c not in declined
                and "Land" not in cards[c].types
                and castable_now(board, c)
            ]
            if not castable:
                break
            card = max(
                castable,
                key=lambda c: (c in MANA_SPELLS, minimum_cost(c, 31), -c),
            )
            if card in MANA_SPELLS:
                amount = cast_mana(board, card, weights)
            else:
                amount = cast_spell(board, card)
            if not amount:
                # The model declined this cast (a second copy of a legendary
                # card, say); try the other cards in hand.
                declined.add(card)
                continue
            total += amount
            land_drop(board, priority)
        spent.append(total)
    return spent


def deck_score(spells, lands, *, trials, seed):
    """Mean mana spent over turns 1..8; half the trials on the play."""
    totals = []
    for trial in range(trials):
        turns = play_trial(spells, lands, seed + trial, on_play=trial % 2 == 0)
        totals.append(sum(turns))
    return sum(totals) / len(totals)


# Proposals ------------------------------------------------------------------


def spell_package(eligible, core, route, count, profile, rng):
    """Fill cost buckets from cards castable in the core, then splash the route."""
    core_cards, splash_cards = [], []
    for card, copies in eligible.items():
        inside = any(not m & ~core for m in castable_masks(card))
        target = core_cards if inside else splash_cards
        mask = core if inside else route
        cost = minimum_cost(card, mask)
        pips = minimum_pips(card, mask)
        for _ in range(copies):
            target.append((min(cost, 6), pips, rng.random(), card))
    core_cards.sort(key=lambda row: (row[1], row[2]))
    buckets = {
        b: [row for row in core_cards if max(row[0], 1) == b] for b in range(1, 7)
    }
    want = [round(count * share) for share in profile]
    chosen = []
    for bucket, number in zip(range(1, 7), want):
        chosen.extend(buckets[bucket][:number])
        del buckets[bucket][:number]
    leftovers = sorted(
        (row for rows in buckets.values() for row in rows),
        key=lambda row: (abs(row[0] - 3), row[1], row[2]),
    )
    chosen.extend(leftovers[: max(0, count - len(chosen))])
    if len(chosen) < count:
        splash = sorted(splash_cards, key=lambda row: (row[1], -row[0], row[2]))
        chosen.extend(splash[: count - len(chosen)])
    chosen = chosen[:count]
    if len(chosen) < count:
        return None
    return cover_route(chosen, eligible, route)


def cover_route(chosen, eligible, route):
    """Swap in a spell for each route color that no chosen spell needs.

    The spell swapped out is the one furthest from cost 3 whose removal keeps
    every covered color covered. Returns None when no pool spell needs some
    route color.
    """
    chosen = list(chosen)
    used = Counter(row[3] for row in chosen)

    def covered(rows):
        union = 0
        for row in rows:
            union |= requirement_mask(row[3], route)
        return union

    for bit in (1 << i for i in range(5)):
        if not route & bit or covered(chosen) & bit:
            continue
        candidates = sorted(
            (
                minimum_pips(card, route),
                abs(min(minimum_cost(card, route), 6) - 3),
                card,
            )
            for card, copies in eligible.items()
            if requirement_mask(card, route) & bit and used[card] < copies
        )
        if not candidates:
            return None
        _, _, card = candidates[0]
        before = covered(chosen)
        removable = [
            i
            for i, row in enumerate(chosen)
            if covered(chosen[:i] + chosen[i + 1 :]) == before
        ]
        if not removable:
            return None
        drop = max(removable, key=lambda i: (abs(chosen[i][0] - 3), chosen[i][1], -i))
        used[chosen[drop][3]] -= 1
        used[card] += 1
        cost = min(minimum_cost(card, route), 6)
        chosen[drop] = (cost, minimum_pips(card, route), 0.0, card)
    if covered(chosen) != route:
        return None
    return sorted(row[3] for row in chosen)


def color_demand(spells, route):
    weights = Counter()
    for card in spells:
        payments = [p for _, p in options(card) if not color_mask(p) & ~route]
        for pips in payments:
            for color in pips:
                weights[color] += 1 / len(payments)
    return weights


def basics_for(weights, count, colors):
    values = [weights[c] if c in colors else 0 for c in COLORS]
    if not any(values):
        values = [1.0 if c in colors else 0 for c in COLORS]
    total = sum(values)
    shares = [count * v / total for v in values]
    result = [int(s) for s in shares]
    order = sorted(range(5), key=lambda i: (shares[i] - result[i], -i), reverse=True)
    for i in order[: count - sum(result)]:
        result[i] += 1
    return [BASIC_BY_COLOR[c] for c, n in zip(COLORS, result) for _ in range(n)]


def land_proposal(pool, spells, count, route):
    """Pool duals in the spells' colors, then basics by color demand."""
    weights = color_demand(spells, route)
    needed = {c for c in COLORS if weights[c] > 0}
    nonbasics = []
    for card, copies in sorted(Counter(pool).items()):
        if card in BASICS or card not in DUALS:
            continue
        if set(DUALS[card][0]) <= needed:
            nonbasics.extend([card] * copies)
    nonbasics = nonbasics[: max(0, count - len(needed))]
    weights_left = Counter(weights)
    for card in nonbasics:
        for color in DUALS[card][0]:
            weights_left[color] -= 0.5 * sum(weights.values()) / count
    weights_left = Counter(
        {c: max(v, 0.01) for c, v in weights_left.items() if c in needed}
    )
    return nonbasics + basics_for(
        weights_left, count - len(nonbasics), needed or set(route_colors(route))
    )


def basic_swaps(lands):
    counts = Counter(c for c in lands if c in BASICS)
    for donor in [c for c in BASICS if counts[c]]:
        for recipient in BASICS:
            if recipient != donor and counts[recipient]:
                trial = list(lands)
                trial.remove(donor)
                trial.append(recipient)
                yield sorted(trial)


def build(pool, route, *, seed, screen_trials=24, trials=64, final_trials=256):
    """The best-scoring deck for one pool and route, as a dict.

    ``status`` is "built", or the reason no deck was possible.
    """
    rng = random.Random(seed)
    eligible = eligible_spells(pool, route)
    if sum(eligible.values()) < DECK_SIZE - max(LAND_COUNTS):
        return dict(
            status="too_few_castable_spells",
            route=route,
            eligible=sum(eligible.values()),
        )
    colors = [1 << i for i in range(5) if route & (1 << i)]
    cores = {
        sum(group)
        for size in range(1, min(3, len(colors)) + 1)
        for group in combinations(colors, size)
    }
    cores.add(route)
    evaluated = {}

    def score(spells, lands, number):
        key = (tuple(spells), tuple(sorted(lands)), number)
        if key not in evaluated:
            evaluated[key] = deck_score(spells, lands, trials=number, seed=seed * 7919)
        return evaluated[key]

    screened = []
    for core in sorted(cores):
        for name, profile in PROFILES.items():
            spells = spell_package(eligible, core, route, 23, profile, rng)
            if spells is None:
                continue
            lands = land_proposal(pool, spells, 17, route)
            screened.append((score(spells, lands, screen_trials), core, name))
    if not screened:
        return dict(status="no_package", route=route)
    screened.sort(reverse=True)
    candidates = []
    for _, core, name in screened[:4]:
        for count in LAND_COUNTS:
            spells = spell_package(
                eligible,
                core,
                route,
                DECK_SIZE - count,
                PROFILES[name],
                random.Random(seed),
            )
            if spells is None:
                continue
            lands = land_proposal(pool, spells, count, route)
            candidates.append(
                (score(spells, lands, trials), spells, lands, core, name, count)
            )
    candidates.sort(key=lambda row: row[0], reverse=True)
    best_score, spells, lands, core, name, count = candidates[0]
    improved = True
    while improved:
        improved = False
        for trial_lands in basic_swaps(lands):
            value = score(spells, trial_lands, trials)
            if value > best_score + 1e-9:
                best_score, lands, improved = value, trial_lands, True
                break
    final = deck_score(spells, lands, trials=final_trials, seed=seed * 104729 + 1)
    return dict(
        status="built",
        route=route,
        colors=route_colors(route),
        spells=spells,
        lands=sorted(lands),
        core=core,
        profile=name,
        search_score=best_score,
        score=final,
        evaluated_decks=len(evaluated),
    )


def possible_routes(pool):
    """Routes with enough castable spells, where every color is needed by one."""
    result = []
    for route in range(1, 32):
        eligible = eligible_spells(pool, route)
        if sum(eligible.values()) < DECK_SIZE - max(LAND_COUNTS):
            continue
        needed = 0
        for card in eligible:
            needed |= requirement_mask(card, route)
        if needed == route:
            result.append(route)
    return result


def best_deck(pool, *, seed=0, routes=None):
    """Build for every possible route and keep the highest-scoring deck.

    Returns the deck dict, with ``main`` (40 cards) and ``sideboard`` (the
    rest of the pool) added.
    """
    built = [
        build(pool, route, seed=seed)
        for route in (possible_routes(pool) if routes is None else routes)
    ]
    built = [deck for deck in built if deck["status"] == "built"]
    if not built:
        raise ValueError("No deck can be built from this pool")
    deck = max(built, key=lambda d: (d["score"], -d["route"]))
    main = sorted(deck["spells"] + deck["lands"])
    sideboard = Counter(pool) - Counter(c for c in main if c not in BASICS)
    return dict(deck, main=main, sideboard=sorted(sideboard.elements()))


def validate(pool, spells, lands, route):
    if len(spells) + len(lands) != DECK_SIZE or len(lands) not in LAND_COUNTS:
        raise ValueError("Decks are 40 cards with 16 to 18 lands")
    available = Counter(pool)
    used = Counter(c for c in spells + list(lands) if c not in BASICS)
    if any(n > available[c] for c, n in used.items()):
        raise ValueError("Deck uses more copies than the pool holds")
    for card in spells:
        if not any(not m & ~route for m in castable_masks(card)):
            raise ValueError("Spell cannot be paid for inside the route")
    if required_colors(spells, route) != route:
        raise ValueError("Some route color is not needed by any spell")
    cards = card_facts()
    if any("Land" not in cards[c].types for c in lands):
        raise ValueError("Nonland in the land slots")
