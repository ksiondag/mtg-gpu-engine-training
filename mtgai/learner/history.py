"""Decisions collected during a window, and their training targets.

Each entry holds the engine's history handle (to rebuild the observation
later), the chosen action, its probabilities and value estimate, and which
game, seat and decision it belongs to. At the end of a window each seat's
decisions are linked in order and TD(lambda) returns and GAE advantages are
computed, bootstrapping from the next decision when the game is still going.
"""

import torch


def linked_discounted_sum(delta, next_index, decay):
    """Parallel pointer doubling, retaining independent seat boundaries.

    Finite FP32 summation reassociates the reference reverse recurrence. Numerical
    comparisons need tolerances; it is not bitwise equal to a sequential loop.
    """
    result = delta.clone()
    link = next_index.clone()
    weight = decay
    for _ in range(max(0, (len(delta) - 1).bit_length())):
        valid = link >= 0
        expanded = (
            weight.reshape((-1,) + (1,) * (delta.ndim - 1))
            if isinstance(weight, torch.Tensor)
            else weight
        )
        result = result + expanded * result[link.clamp_min(0)] * valid.reshape(
            (-1,) + (1,) * (delta.ndim - 1)
        )
        if isinstance(weight, torch.Tensor):
            weight = weight * weight[link.clamp_min(0)]
        else:
            weight *= weight
        link = torch.where(valid, link[link.clamp_min(0)], -1)
    return result


class History:
    schema = 2

    def __init__(self, capacity, candidates=256, device="cuda"):
        self.capacity = capacity
        self.device = torch.device(device)
        self.ordinal = 0
        self.grouped = False
        self.handles = torch.zeros(capacity, device=device, dtype=torch.long)
        self.actions = torch.zeros_like(self.handles)
        self.log_probs = torch.zeros((capacity, candidates), device=device)
        self.values = torch.zeros((capacity, 3), device=device)
        for name in (
            "episodes",
            "seats",
            "versions",
            "formats",
            "order",
            "stream_order",
            "closed",
            "decision_ids",
            "decision_kinds",
        ):
            setattr(self, name, torch.zeros_like(self.handles))
        self.rewards = torch.zeros(capacity, 2, device=device)
        self.occupied = torch.zeros(capacity, device=device, dtype=torch.bool)
        self.retired = torch.zeros_like(self.occupied)

    def append(
        self,
        handles,
        actions,
        log_probs,
        values,
        identities,
        seats,
        version,
        formats,
        decision_ids=None,
        decision_kinds=None,
    ):
        n = len(handles)
        slots = (~self.occupied).nonzero().flatten()[:n]
        if len(slots) != n:
            raise RuntimeError("Learner history capacity exhausted")
        identities = torch.as_tensor(identities, device=self.device, dtype=torch.long)
        seats = torch.as_tensor(seats, device=self.device, dtype=torch.long)
        same = (
            (identities[:, None] == self.episodes[None])
            & (seats[:, None] == self.seats[None])
            & self.occupied[None]
        )
        sentinel = torch.iinfo(torch.long).max
        first = torch.where(same, self.stream_order[None], sentinel).amin(-1)
        incoming = (identities[:, None] == identities[None]) & (
            seats[:, None] == seats[None]
        )
        ordinals = torch.arange(n, device=self.device) + self.ordinal
        first = torch.minimum(
            first, torch.where(incoming, ordinals[None], sentinel).amin(-1)
        )
        self.handles[slots] = handles
        self.actions[slots] = actions
        self.log_probs[slots] = log_probs
        self.values[slots] = values
        self.episodes[slots] = identities
        self.seats[slots] = seats
        self.versions[slots] = version
        self.formats[slots] = torch.as_tensor(
            formats, device=self.device, dtype=torch.long
        )
        self.order[slots] = ordinals
        self.stream_order[slots] = first
        self.closed[slots] = 0
        self.occupied[slots] = True
        self.decision_ids[slots] = ordinals if decision_ids is None else decision_ids
        self.decision_kinds[slots] = 0 if decision_kinds is None else decision_kinds
        if decision_ids is not None and decision_kinds is not None:
            self.grouped = True
        self.ordinal += n
        return slots

    def close(self, identities, rewards=None):
        identities = torch.as_tensor(identities, device=self.device).flatten()
        if rewards is None:
            closing = torch.isin(self.episodes, identities) & self.occupied
            self.closed[closing] = 2
        else:
            rewards = torch.as_tensor(
                rewards, device=self.device, dtype=torch.float32
            ).reshape(-1, 2)
            if len(identities) != len(rewards) or not (
                ((rewards == -1) | (rewards == 0) | (rewards == 1)).all()
                & (rewards.sum(-1) == 0).all()
            ):
                raise ValueError("Invalid true terminal result")
            matches = (self.episodes[:, None] == identities[None]) & self.occupied[
                :, None
            ]
            closing = matches.any(-1)
            self.closed[closing] = 1
            self.rewards[closing] = rewards[matches[closing].long().argmax(-1)]

    def prepare(self, schedule):
        slots = self.occupied.nonzero().flatten()
        slots = slots[self.order[slots].argsort(stable=True)]
        slots = slots[self.stream_order[slots].argsort(stable=True)]
        n = len(slots)
        if not n:
            return None
        groups = self.stream_order[slots]
        same = groups[1:] == groups[:-1]
        next_index = torch.arange(n, device=self.device) + 1
        last = torch.cat((~same, torch.ones(1, device=self.device, dtype=torch.bool)))
        next_index = torch.where(last, -1, next_index)
        terminal = self.closed[slots] == 1
        values = self.values[slots]
        following = values[next_index.clamp(0, n - 1)]
        categories = (
            self.rewards[slots].gather(1, self.seats[slots, None]).squeeze(-1).long()
            + 1
        )
        boundary = torch.nn.functional.one_hot(categories, 3).to(values.dtype)
        following = torch.where(
            last[:, None], torch.where(terminal[:, None], boundary, values), following
        )
        delta = following - values
        # A declaration's conditional factors consume no game time. Apply
        # the published trace decay only when crossing a real decision ID.
        following_slots = slots[next_index.clamp(0, n - 1)]
        internal = (
            (~last)
            & (self.decision_ids[slots] == self.decision_ids[following_slots])
            & (self.decision_kinds[slots] != 0)
            & (self.decision_kinds[slots] == self.decision_kinds[following_slots])
        )
        td_decay = (
            torch.where(internal, 1.0, schedule.td_lambda)
            if self.grouped
            else schedule.td_lambda
        )
        advantage_decay = (
            torch.where(internal, 1.0, schedule.advantage_lambda)
            if self.grouped
            else schedule.advantage_lambda
        )
        returns = values + linked_discounted_sum(delta, next_index, td_decay)
        advantages = linked_discounted_sum(
            delta @ values.new_tensor([-1.0, 0.0, 1.0]), next_index, advantage_decay
        )
        eligible = ~last | terminal
        self.retired.zero_()
        self.retired[slots] = eligible | (self.closed[slots] != 0)
        chosen = slots[eligible]
        if not len(chosen):
            return None
        adv = advantages[eligible]
        threshold = (
            adv.abs()
            .quantile(schedule.advantage_filter_quantile)
            .clamp_min(schedule.advantage_filter_floor)
        )
        # Reporting/chunk provenance is a compact window-boundary transfer.
        compact = (
            torch.stack(
                (
                    self.episodes[slots],
                    self.seats[slots],
                    groups,
                    eligible.long(),
                    terminal.long(),
                ),
                1,
            )
            .cpu()
            .tolist()
        )
        chunks = []
        for i, record in enumerate(compact):
            episode, seat, group, ok, true = record
            if i == 0 or compact[i - 1][2] != group:
                chunks.append(
                    dict(episode=episode, seat=seat, terminal=bool(true), positions=[])
                )
            if ok:
                chunks[-1]["positions"].append(i)
        chunks = [
            dict(
                episode=c["episode"],
                seat=c["seat"],
                terminal=c["terminal"],
                slots=slots[c["positions"]],
            )
            for c in chunks
            if c["positions"]
        ]
        return dict(
            slots=chosen,
            returns=returns[eligible],
            advantages=adv,
            training_mask=adv.abs() >= threshold,
            threshold=threshold,
            chunks=chunks,
        )

    def release(self):
        slots = self.retired.nonzero().flatten()
        handles = self.handles[slots].clone()
        self.occupied[slots] = False
        self.retired.zero_()
        return handles

    def state_dict(self):
        return dict(
            schema=self.schema,
            capacity=self.capacity,
            ordinal=self.ordinal,
            grouped=self.grouped,
            **{k: v for k, v in vars(self).items() if isinstance(v, torch.Tensor)},
        )

    def load_state_dict(self, state):
        if state["schema"] != self.schema or state["capacity"] != self.capacity:
            raise ValueError("History schema/capacity mismatch")
        self.ordinal = state["ordinal"]
        self.grouped = state["grouped"]
        for k, v in state.items():
            if isinstance(v, torch.Tensor):
                getattr(self, k).copy_(v)
