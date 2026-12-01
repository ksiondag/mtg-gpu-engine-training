"""Draft picks and deck building by the setup policy, and the deck pool.

Each window the setup policy builds new decks: Sealed pools from six
boosters, and eight-seat drafts where every seat picks with the same policy.
For each pool it then chooses a deck size, a land count and how many copies
of each card to play, in a fixed order (spells, then nonbasic lands, then the
five basics). Every learned choice is recorded on a :class:`DecisionTape`.

The :class:`DeckPool` keeps each deck with its recorded choices. Games pair
two decks of the same format drawn independently. Only completed games credit
a deck; at the end of the window each deck's choices get Monte Carlo outcome
targets from its games.
"""

from collections import Counter
import math

import torch
from torch.nn import functional as F

from mtgai.learner.boosters import boosters
from mtgai.learner.frames import model_inputs, structured_prior
from mtgai.learner.history import linked_discounted_sum

DRAFT, PICK = 1, 101
SPELL_COUNT, LAND_COUNT, BASIC_COUNT = 111, 112, 113
SIZE_BUDGET, LAND_BUDGET = 114, 115
BUILD_MODE = 202
ACTION_VERSION = 4
MINIMUM_DECK = 40


class TapeRecord:
    """One learned choice: where it sits on its tape and who made it."""

    def __init__(self, tape, position, tokens, candidates, policy_version):
        self.tape = tape
        self.position = position
        self.tokens = tokens
        self.candidates = candidates
        self.policy_version = policy_version
        self.episode_id = None


class DecisionTape:
    """Batched choices, kept as one padded tensor block per tape."""

    def __init__(self):
        self.steps = []

    def sample(self, model, frame, rows, version, phase, generator):
        with torch.no_grad():
            inputs = model_inputs(frame)
            prediction = model(**inputs)
            actions = torch.multinomial(
                prediction["log_probs"].exp() * frame["candidate_mask"],
                1,
                generator=generator,
            ).squeeze(-1)
            prior = structured_prior(
                frame["families"], frame["sources"], frame["candidate_mask"]
            )
            self.steps.append(
                (
                    rows.clone(),
                    {k: v.detach().clone() for k, v in inputs.items()},
                    actions.clone(),
                    prediction["log_probs"].clone(),
                    prediction["outcome"].clone(),
                    prior.clamp_min(1e-30).log(),
                    prediction["entropy"].clone(),
                    version,
                    phase,
                )
            )
        return actions

    def export(self, count):
        """Records per seat; the tensors stay on the tape."""
        trajectories = [[] for _ in range(count)]
        if not self.steps:
            return trajectories
        self.compiled = {}
        max_t = max(step[1]["cards"].shape[1] for step in self.steps)
        max_a = max(step[1]["candidate_cards"].shape[1] for step in self.steps)
        for key in self.steps[0][1]:
            values = []
            for step in self.steps:
                value = step[1][key]
                if key != "context":
                    length = max_a if key.startswith("candidate") else max_t
                    pad = (
                        (0, length - value.shape[1])
                        if value.ndim == 2
                        else (0, 0, 0, length - value.shape[1])
                    )
                    value = F.pad(value, pad)
                values.append(value)
            self.compiled[key] = torch.cat(values)
        for key, index in (
            ("actions", 2),
            ("log_probs", 3),
            ("values", 4),
            ("prior_log_probs", 5),
            ("entropy_predictions", 6),
        ):
            values = [step[index] for step in self.steps]
            if key in ("log_probs", "prior_log_probs"):
                values = [F.pad(v, (0, max_a - v.shape[1]), value=-1e9) for v in values]
            self.compiled[key] = torch.cat(values)
        self.compiled["construction"] = torch.cat(
            [
                torch.full(
                    (len(step[0]),),
                    step[8] == "construct",
                    device=step[0].device,
                    dtype=torch.bool,
                )
                for step in self.steps
            ]
        )
        offset = 0
        for rows, frame, _, log_probs, _, _, _, version, _ in self.steps:
            for i, seat in enumerate(rows.tolist()):
                trajectories[seat].append(
                    TapeRecord(
                        self,
                        offset + i,
                        frame["cards"].shape[1],
                        log_probs.shape[1],
                        version,
                    )
                )
            offset += len(rows)
        self.steps = []
        return trajectories

    def gather(self, records):
        device = self.compiled["actions"].device
        positions = torch.tensor([r.position for r in records], device=device)
        t = max(r.tokens for r in records)
        a = max(r.candidates for r in records)
        batch = {}
        for key, value in self.compiled.items():
            result = value[positions]
            if key in ("cards", "features", "token_mask"):
                result = result[:, :t]
            if key.startswith("candidate") or key in ("log_probs", "prior_log_probs"):
                result = result[:, :a]
            batch[key] = result
        batch["policy_versions"] = torch.tensor(
            [r.policy_version for r in records], device=device
        )
        batch["action_versions"] = torch.full(
            (len(records),), ACTION_VERSION, device=device
        )
        batch["episode_ids"] = torch.tensor(
            [-1 if r.episode_id is None else r.episode_id for r in records],
            device=device,
        )
        return batch


def pad_and_concatenate(batches):
    """Pad variable-width choice batches to one population."""
    if not batches:
        return None
    result = {}
    for key, value in batches[0].items():
        if not isinstance(value, torch.Tensor):
            continue
        tensors = [b[key] for b in batches]
        shape = [max(v.shape[d] for v in tensors) for d in range(1, value.ndim)]
        padded = []
        for tensor in tensors:
            fill = -1e9 if key in ("log_probs", "prior_log_probs") else 0
            target = tensor.new_full((len(tensor), *shape), fill)
            target[(slice(None), *(slice(0, n) for n in tensor.shape[1:]))] = tensor
            padded.append(target)
        result[key] = torch.cat(padded)
    return result


def stack_records(records):
    if not records:
        raise ValueError("Empty setup trajectory")
    groups = []
    for record in records:
        if not groups or groups[-1][0].tape is not record.tape:
            groups.append([])
        groups[-1].append(record)
    return pad_and_concatenate([group[0].tape.gather(group) for group in groups])


def compact(counts):
    """Sorted columns with a nonzero count, padded after the real entries."""
    columns = torch.arange(counts.shape[1], device=counts.device).expand_as(counts)
    order = torch.where(counts > 0, columns, counts.shape[1]).sort(-1).values
    lengths = (counts > 0).sum(-1)
    n = int(lengths.max())
    order = order[:, :n].clamp_max(counts.shape[1] - 1)
    mask = torch.arange(n, device=counts.device)[None] < lengths[:, None]
    return order, mask, lengths


class DraftState:
    """Picked cards per seat, as counts over the whole vocabulary."""

    def __init__(self, catalog, seats, capacity, device):
        self.device = torch.device(device)
        self.ids = torch.tensor(catalog.printings, device=device)
        basics = torch.tensor(sorted(catalog.basic_ids.values()), device=device)
        self.basic = torch.isin(self.ids, basics)
        self.land = torch.tensor(
            [catalog.entries[p].is_land for p in catalog.printings],
            dtype=torch.bool,
            device=device,
        )
        self.capacity = capacity
        self.pool = torch.zeros((seats, len(self.ids)), device=device, dtype=torch.long)
        self.history = torch.zeros((seats, capacity), device=device, dtype=torch.long)
        self.lengths = torch.zeros(seats, device=device, dtype=torch.long)

    def frame(self, rows, offer, *, pack, pick):
        """The seat's own picks and the current pack; nothing about other seats."""
        columns, mask, lengths = compact(self.pool[rows])
        cards = torch.where(mask, self.ids[columns], 0)
        counts = self.pool[rows].gather(1, columns) * mask
        if cards.shape[1] == 0:
            cards = torch.zeros((len(rows), 1), dtype=torch.long, device=self.device)
            mask = torch.zeros_like(cards, dtype=torch.bool)
            counts = torch.zeros_like(cards)
            columns = torch.zeros_like(cards)
        features = torch.zeros((*cards.shape, 16), device=self.device)
        features[..., 0] = counts
        features[..., 5] = mask
        features[..., 6] = ~self.land[columns] & mask
        features[..., 7] = self.land[columns] & ~self.basic[columns] & mask
        features[..., 8] = self.basic[columns] & mask
        features[..., 11] = counts
        features[..., 12] = mask
        choices, candidate_mask, _ = compact(offer)
        candidate_cards = torch.where(candidate_mask, self.ids[choices], 0)
        candidate_features = torch.zeros(
            (*candidate_cards.shape, 16), device=self.device
        )
        candidate_features[..., 0] = PICK
        candidate_features[..., 1] = 1
        candidate_features[..., 2] = offer.gather(1, choices) * candidate_mask
        context = torch.zeros((len(rows), 16), device=self.device)
        context[:, 0] = DRAFT
        context[:, 1] = PICK
        context[:, 2] = self.lengths[rows]
        context[:, 3] = self.capacity
        context[:, 4] = self.pool[rows].sum(-1)
        context[:, 5] = 64
        context[:, 6] = MINIMUM_DECK
        context[:, 7:12] = -1  # No deck budget exists yet during the draft.
        context[:, 12] = self.pool[rows].sum(-1)
        context[:, 13] = lengths
        context[:, 14] = pack
        context[:, 15] = pick
        return dict(
            cards=cards,
            features=features,
            token_mask=mask,
            context=context,
            candidate_cards=candidate_cards,
            candidate_features=candidate_features,
            candidate_mask=candidate_mask,
            families=torch.full_like(candidate_cards, PICK),
            sources=candidate_cards,
        )

    def pick(self, rows, cards):
        self.history[rows, self.lengths[rows]] = cards
        self.lengths[rows] += 1
        columns = torch.searchsorted(self.ids, cards)
        self.pool.index_put_((rows, columns), torch.ones_like(rows), accumulate=True)


class DeckState:
    """Deck building: size, then land count, then a count for each card.

    Every pool card and the five basics are visible throughout. The legal
    range of each choice keeps an exact deck of the chosen size and land
    count reachable.
    """

    def __init__(self, pools, catalog, *, capacity, device):
        if type(capacity) is not int or not MINIMUM_DECK <= capacity <= 64:
            raise ValueError("Deck capacity must be 40..64")
        self.capacity = capacity
        self.device = torch.device(device)
        basics = sorted(catalog.basic_ids.values())
        tokens, counts, kinds, orders = [], [], [], []
        for pool in pools:
            amount = Counter(pool)
            ids = sorted(set(pool) | set(basics))
            families = []
            for card in ids:
                entry = catalog.entries[card]
                if card in basics:
                    family = BASIC_COUNT
                elif entry.is_land:
                    if "Basic" in entry.types:
                        raise ValueError("Unrecognized basic land printing")
                    family = LAND_COUNT
                elif entry.is_spell:
                    family = SPELL_COUNT
                else:
                    raise ValueError("Pool card is neither a spell nor a land")
                families.append(family)
            tokens.append(ids)
            counts.append([amount[c] for c in ids])
            kinds.append(families)
            orders.append(sorted(range(len(ids)), key=lambda i: (families[i], ids[i])))
        self.b = len(pools)
        width = max(map(len, tokens), default=0)

        def padded(rows):
            return torch.tensor(
                [row + [0] * (width - len(row)) for row in rows],
                dtype=torch.long,
                device=device,
            ).reshape(self.b, width)

        self.ids = padded(tokens)
        self.pool = padded(counts)
        self.kinds = padded(kinds)
        self.order = padded(orders)
        # Two budget choices precede the per-card counts.
        self.steps = torch.tensor(
            [len(v) + 2 for v in orders], dtype=torch.long, device=device
        )
        self.max_choices = width + 2
        self.cursor = torch.zeros(self.b, dtype=torch.long, device=device)
        self.chosen = torch.zeros_like(self.pool)
        self.decided = torch.zeros_like(self.pool, dtype=torch.bool)
        self.lengths = torch.zeros(self.b, dtype=torch.long, device=device)
        self.active = self.cursor < self.steps
        self.size_budget = torch.full_like(self.cursor, -1)
        self.land_budget = torch.full_like(self.cursor, -1)

    def frame(self, rows):
        cursor = self.cursor[rows]
        size_choice, land_choice = cursor == 0, cursor == 1
        budget_choice = cursor < 2
        column = self.order[rows, (cursor - 2).clamp_min(0)]
        card = self.ids[rows, column]
        family = self.kinds[rows, column]
        card = torch.where(budget_choice, 0, card)
        family = torch.where(size_choice, SIZE_BUDGET, family)
        family = torch.where(land_choice, LAND_BUDGET, family)
        basic = family == BASIC_COUNT
        original = torch.where(budget_choice, 0, self.pool[rows, column])
        chosen = self.chosen[rows]
        kinds = self.kinds[rows]
        n, land = self.size_budget[rows], self.land_budget[rows]
        spell = torch.where(land >= 0, n - land, -1)
        remaining_spell = torch.where(
            land >= 0, spell - (chosen * (kinds == SPELL_COUNT)).sum(-1), -1
        )
        remaining_land = torch.where(
            land >= 0, land - (chosen * (kinds != SPELL_COUNT)).sum(-1), -1
        )
        # Spell copies still to visit after this one; earlier counts always
        # leave enough of them to reach the spell budget exactly.
        future_spell = (
            self.pool[rows] * (kinds == SPELL_COUNT) * ~self.decided[rows]
        ).sum(-1) - torch.where(family == SPELL_COUNT, original, 0)
        minimum = torch.zeros_like(cursor)
        maximum = torch.where(
            basic, remaining_land, torch.minimum(original, remaining_land)
        )
        minimum = torch.where(
            family == SPELL_COUNT,
            (remaining_spell - future_spell).clamp_min(0),
            minimum,
        )
        maximum = torch.where(
            family == SPELL_COUNT, torch.minimum(original, remaining_spell), maximum
        )
        last = cursor == self.steps[rows] - 1
        minimum = torch.where(last, remaining_land, minimum)
        total_spells = (self.pool[rows] * (kinds == SPELL_COUNT)).sum(-1)
        minimum = torch.where(land_choice, (n - total_spells).clamp_min(0), minimum)
        maximum = torch.where(land_choice, n, maximum)
        minimum = torch.where(size_choice, MINIMUM_DECK, minimum)
        maximum = torch.where(size_choice, self.capacity, maximum)
        quantities = torch.arange(self.capacity + 1, device=self.device)
        mask = (quantities[None] >= minimum[:, None]) & (
            quantities[None] <= maximum[:, None]
        )
        if not bool(mask.any(-1).all()):
            raise ValueError("No legal count in this deck-building state")
        cards = self.ids[rows]
        token_mask = cards != 0
        features = torch.zeros((*cards.shape, 16), device=self.device)
        features[..., 0] = self.pool[rows]
        features[..., 1] = chosen
        features[..., 2] = self.decided[rows]
        features[..., 3] = self.decided[rows] & (chosen == 0)
        features[..., 4] = self.decided[rows] & (chosen > 0)
        features[..., 5] = ~self.decided[rows] & token_mask
        for offset, kind in enumerate((SPELL_COUNT, LAND_COUNT, BASIC_COUNT)):
            features[..., 6 + offset] = kinds == kind
        features[torch.arange(len(rows), device=self.device), column, 9] = (
            ~budget_choice
        ).float()
        features[..., 10] = kinds == BASIC_COUNT
        features[..., 11] = (self.pool[rows] - chosen).clamp_min(0)
        features[..., 12] = self.pool[rows] > 0
        context = torch.zeros((len(rows), 16), device=self.device)
        for offset, value in enumerate(
            (
                torch.full_like(cursor, BUILD_MODE),
                family,
                cursor,
                self.steps[rows],
                self.lengths[rows],
                torch.full_like(cursor, self.capacity),
                torch.full_like(cursor, MINIMUM_DECK),
                n,
                land,
                spell,
                remaining_spell,
                remaining_land,
                self.pool[rows].sum(-1),
                token_mask.sum(-1),
                self.steps[rows] - cursor,
                (land >= 0).long(),
            )
        ):
            context[:, offset] = value
        candidate_features = torch.zeros(
            (len(rows), self.capacity + 1, 16), device=self.device
        )
        for offset, value in enumerate(
            (
                family,
                None,
                original,
                basic,
                minimum,
                maximum,
                self.lengths[rows],
                n,
                land,
                spell,
                remaining_spell,
                remaining_land,
                self.steps[rows] - cursor,
            )
        ):
            candidate_features[..., offset] = (
                quantities[None] if value is None else value[:, None]
            )
        return dict(
            cards=cards.clone(),
            features=features,
            token_mask=token_mask,
            context=context,
            candidate_cards=card[:, None].expand(-1, self.capacity + 1),
            candidate_features=candidate_features,
            candidate_mask=mask,
            families=family[:, None].expand(-1, self.capacity + 1),
            sources=card[:, None].expand(-1, self.capacity + 1),
        )

    def apply(self, rows, quantities):
        frame = self.frame(rows)
        if not bool(frame["candidate_mask"].gather(1, quantities[:, None]).all()):
            raise ValueError("Count outside the legal range")
        cursor = self.cursor[rows]
        self.size_budget[rows[cursor == 0]] = quantities[cursor == 0]
        self.land_budget[rows[cursor == 1]] = quantities[cursor == 1]
        item = cursor >= 2
        item_rows = rows[item]
        column = self.order[item_rows, cursor[item] - 2]
        self.chosen[item_rows, column] = quantities[item]
        self.decided[item_rows, column] = True
        self.lengths[item_rows] += quantities[item]
        self.cursor[rows] += 1
        self.active[rows] = self.cursor[rows] < self.steps[rows]
        done = rows[~self.active[rows]]
        if not bool((self.lengths[done] == self.size_budget[done]).all()):
            raise RuntimeError("Finished deck differs from its size budget")
        lands = (self.chosen[done] * (self.kinds[done] != SPELL_COUNT)).sum(-1)
        if not bool((lands == self.land_budget[done]).all()):
            raise RuntimeError("Finished deck differs from its land budget")


def validate_deck(pool, main, sideboard, basics):
    if len(main) < MINIMUM_DECK:
        raise ValueError("Deck below the Limited minimum")
    available = Counter(pool)
    used = Counter(main) + Counter(sideboard)
    if any(used[c] != n for c, n in available.items() if c not in basics):
        raise ValueError("Nonbasic pool cards not conserved")
    if any(c not in available and c not in basics for c in used):
        raise ValueError("Card outside the pool")
    if any(used[c] < n for c, n in available.items()):
        raise ValueError("Pool copies disappeared")


class SetupFactory:
    """Builds pools and decks with the setup policy."""

    def __init__(self, catalog, *, graphs=None):
        self.catalog = catalog
        self.boosters = boosters(catalog.code)
        self.graphs = graphs

    def sampler(self, model):
        if self.graphs is None:
            return model

        def sample(**inputs):
            return self.graphs.inference_forward(model, inputs)

        return sample

    def draft(self, seeds, model, version, generator):
        """Eight-seat drafts; returns each seat's picks and its choices."""
        packs = [self.boosters.draft_packs(seed) for seed in seeds]
        device = next(model.parameters()).device
        bank = torch.tensor(packs, device=device, dtype=torch.long)
        seats = len(seeds) * 8
        state = DraftState(self.catalog, seats, bank.shape[-1] * 3, device)
        rows = torch.arange(seats, device=device)
        pod, seat = rows // 8, rows % 8
        tape = DecisionTape()
        sampler = self.sampler(model)
        for pack in range(3):
            direction = 1 if pack in (0, 2) else -1
            for pick in range(bank.shape[-1]):
                origin = (seat - direction * pick) % 8
                offer = bank[pod, pack, origin]
                counts = torch.zeros_like(state.pool)
                columns = torch.searchsorted(state.ids, offer).clamp_max(
                    len(state.ids) - 1
                )
                counts.scatter_add_(1, columns, (offer != 0).long())
                frame = state.frame(rows, counts, pack=pack, pick=pick)
                learned = frame["candidate_mask"].sum(-1) > 1
                actions = frame["candidate_mask"].long().argmax(-1)
                if bool(learned.any()):
                    selected = {k: v[learned] for k, v in frame.items()}
                    actions[learned] = tape.sample(
                        sampler, selected, rows[learned], version, "draft", generator
                    )
                cards = frame["candidate_cards"].gather(1, actions[:, None]).squeeze(-1)
                position = (offer == cards[:, None]).long().argmax(-1)
                bank[pod, pack, origin, position] = 0
                state.pick(rows, cards)
        return state.history.tolist(), tape.export(seats)

    def build(self, pools, model, version, *, capacity, generator):
        """Decks for the given pools; returns decks and each pool's choices."""
        if model.capacity != capacity:
            raise ValueError("Setup model and deck capacities differ")
        if not pools:
            return [], []
        state = DeckState(
            pools,
            self.catalog,
            capacity=capacity,
            device=next(model.parameters()).device,
        )
        tape = DecisionTape()
        sampler = self.sampler(model)
        for _ in range(state.max_choices):
            rows = state.active.nonzero().flatten()
            if not len(rows):
                break
            frame = state.frame(rows)
            learned = frame["candidate_mask"].sum(-1) > 1
            quantities = frame["candidate_mask"].long().argmax(-1)
            if bool(learned.any()):
                selected = {k: v[learned] for k, v in frame.items()}
                quantities[learned] = tape.sample(
                    sampler, selected, rows[learned], version, "construct", generator
                )
            state.apply(rows, quantities)
        if bool(state.active.any()):
            raise RuntimeError("Deck building did not finish")
        basics = set(self.catalog.basic_ids.values())
        decks = []
        for pool, ids, chosen, counts in zip(
            pools, state.ids.tolist(), state.chosen.tolist(), state.pool.tolist()
        ):
            main = [card for card, count in zip(ids, chosen) for _ in range(count)]
            sideboard = [
                card
                for card, available, count in zip(ids, counts, chosen)
                for _ in range(max(0, available - count))
            ]
            validate_deck(pool, main, sideboard, basics)
            decks.append(dict(main=main, sideboard=sideboard))
        return decks, tape.export(len(pools))


class DeckPool:
    """Decks built this window, plus older decks still in a running game."""

    def __init__(self):
        self.registry = {}
        self.available = []
        self.next_id = 0
        self.completed_games = 0
        self.credited = set()

    def generate(self, factory, model, version, seed, generator, *, pairs, capacity):
        """New Sealed and Draft decks. Half the pairs are Sealed, half Draft.

        A Draft pod of eight seats yields four pairs; each pair is two decks.
        """
        sealed = max(1, pairs // 2)
        draft = max(1, pairs - sealed)
        pools, records, formats, seats = [], [], [], []
        for _ in range(sealed):
            for seat in range(2):
                pool, _ = factory.boosters.sealed_pool(seed())
                pools.append(pool)
                records.append([])
                formats.append("sealed")
                seats.append(seat)
        if draft:
            seeds = [seed() for _ in range(math.ceil(draft / 4))]
            picked, picks = factory.draft(seeds, model, version, generator)
            pools.extend(picked)
            records.extend(picks)
            formats.extend("draft" for _ in picked)
            seats.extend(seat for _ in seeds for seat in range(8))
        decks, building = factory.build(
            pools, model, version, capacity=capacity, generator=generator
        )
        self.available = []
        for deck, trajectory, steps, format, seat in zip(
            decks, records, building, formats, seats, strict=True
        ):
            trajectory.extend(steps)
            identity = self.next_id
            self.next_id += 1
            for record in trajectory:
                record.episode_id = identity
            self.registry[identity] = dict(
                id=identity,
                format=format,
                seat=seat,
                policy_version=version,
                deck=deck,
                setup=trajectory,
                outcomes=[],
            )
            self.available.append(identity)

    def begin_window(self, live):
        """Keep this window's decks and those in running games; reset credit."""
        keep = set(self.available) | {i for pair in live for i in pair}
        if keep - self.registry.keys():
            raise ValueError("Unknown deck in a running game")
        self.registry = {i: item for i, item in self.registry.items() if i in keep}
        for item in self.registry.values():
            item["outcomes"] = []
        self.completed_games = 0
        self.credited = set()

    def sample_indices(self, count, generator, device):
        """Pick a format in proportion to its decks, then two decks of it.

        Both seats may get the same deck.
        """
        if not self.available:
            raise RuntimeError("The deck pool is empty")
        groups = {}
        for index, identity in enumerate(self.available):
            groups.setdefault(self.registry[identity]["format"], []).append(index)
        format_draw = torch.randint(
            len(self.available), (count,), device=device, generator=generator
        )
        indices = torch.zeros((count, 2), dtype=torch.long, device=device)
        is_draft = torch.tensor(
            [self.registry[i]["format"] == "draft" for i in self.available],
            device=device,
            dtype=torch.bool,
        )
        chosen_draft = is_draft[format_draw]
        for name, positions in groups.items():
            table = torch.tensor(positions, dtype=torch.long, device=device)
            draws = torch.randint(
                len(positions), (count, 2), device=device, generator=generator
            )
            indices = torch.where(
                (chosen_draft == (name == "draft"))[:, None], table[draws], indices
            )
        return indices, chosen_draft.long()

    def complete(self, identities, rewards, *, episode):
        if (
            len(identities) != 2
            or len({self.registry[i]["format"] for i in identities}) != 1
        ):
            raise ValueError("A game needs two decks of one format")
        if sorted(rewards) not in ([-1, 1], [0, 0]):
            raise ValueError("Only completed two-player results credit decks")
        if episode in self.credited:
            raise ValueError("A game can credit its decks only once")
        for identity, reward in zip(identities, rewards, strict=True):
            self.registry[identity]["outcomes"].append(reward)
        self.credited.add(episode)
        self.completed_games += 1

    def targets(self, schedule, iteration):
        """Training population for decks with at least one completed game.

        Returns are the mean outcome. Advantages add an entropy bonus: the
        choices' surprise (relative to the uniform prior while building)
        against the predicted future entropy, as in the reference.
        """
        batches = []
        lengths = []
        for item in self.registry.values():
            if not item["outcomes"]:
                continue
            batch = stack_records(item["setup"])
            outcomes = torch.tensor(
                item["outcomes"], device=batch["values"].device, dtype=torch.long
            )
            terminal = F.one_hot(outcomes + 1, 3).float().mean(0)
            batch["terminal"] = terminal.expand(len(item["setup"]), 3)
            batches.append(batch)
            lengths.append(len(item["setup"]))
        if not batches:
            return None, 0
        population = pad_and_concatenate(batches)
        n = len(population["actions"])
        device = population["actions"].device
        links = torch.arange(n, device=device) + 1
        links[torch.tensor(lengths, device=device).cumsum(0) - 1] = -1
        reference = torch.where(
            population["construction"][:, None], population["prior_log_probs"], 0.0
        )
        surprise = (
            -(population["log_probs"] - reference)
            .gather(1, population["actions"][:, None])
            .squeeze(-1)
        )
        future = linked_discounted_sum(surprise, links, 1.0)
        population["returns"] = population.pop("terminal").clone()
        population["advantages"] = (
            population["returns"] - population["values"]
        ) @ population["values"].new_tensor([-1.0, 0.0, 1.0]) + schedule.at(iteration)[
            "setup_temperature"
        ] * (future - 10 * population.pop("entropy_predictions"))
        population["entropy_returns"] = future / 10
        return population, len(batches)

    def state_dict(self):
        return dict(
            registry=self.registry,
            available=self.available,
            next_id=self.next_id,
            completed_games=self.completed_games,
            credited=self.credited,
        )

    def load_state_dict(self, state):
        for key, value in state.items():
            setattr(self, key, value)
