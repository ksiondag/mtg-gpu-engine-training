"""GPU input/chance journal; host work is confined to explicit incident exports."""

from mtgai.rules import policy_schema as p
from mtgai.rules import schema as a

SCHEMA = "rules-policy-input-journal-v1"
RNG_SCHEMA = "native-weyl32-rejection-v1"


class InputJournal:
    def __init__(self, resident, capacity):
        import torch

        if type(capacity) is not int or capacity < 1:
            raise ValueError("Positive journal capacity required")
        self.resident, self.capacity = resident, capacity
        self.records = torch.zeros(
            (resident.games, capacity, 8), dtype=torch.int64, device=resident.device
        )
        self.counts = torch.zeros(
            resident.games, dtype=torch.int32, device=resident.device
        )
        self.requests = resident.bridge.meta[:, p.META["request"]].clone()
        self.available = torch.ones(
            resident.games, dtype=torch.bool, device=resident.device
        )

    def reset(self, mask):
        import torch

        self.counts.masked_fill_(mask, 0)
        self.requests.copy_(
            torch.where(
                mask, self.resident.bridge.meta[:, p.META["request"]], self.requests
            )
        )
        self.available |= mask

    def preflight(self, mask):
        overflow = mask & ((self.counts >= self.capacity) | ~self.available)
        self.resident.faults.masked_fill_(overflow, 9015)
        # The operation invalidates the frame afterward. Keeping this borrowed
        # frame avoids repeating the entire native prepare before every input.
        return mask & ~overflow

    def append(self, operation, mask, *, selected=None, handles=None, budget=0):
        r = self.resident
        r.module.launch(
            "lifecycle_journal",
            [
                self.records,
                self.counts,
                mask,
                operation,
                r.bridge.episodes if selected is None else selected,
                r.bridge.projection.outputs["handles"] if handles is None else handles,
                r.batch.headers,
                len(a.H),
                a.H["shuffle_rng"],
                budget,
                self.capacity,
                r.games,
            ],
            r.games,
        )

    def state_dict(self):
        return dict(
            schema=SCHEMA,
            capacity=self.capacity,
            **{
                name: getattr(self, name).cpu().clone()
                for name in ("records", "counts", "requests", "available")
            },
        )

    def load_state_dict(self, state):
        import torch

        if state.get("schema") != SCHEMA or state.get("capacity") != self.capacity:
            raise ValueError("Journal checkpoint schema changed")
        for name in ("records", "counts", "requests", "available"):
            target, value = getattr(self, name), state[name]
            if (
                not isinstance(value, torch.Tensor)
                or value.shape != target.shape
                or value.dtype != target.dtype
            ):
                raise ValueError("Journal checkpoint layout changed")
        if bool(((state["counts"] < 0) | (state["counts"] > self.capacity)).any()):
            raise ValueError("Journal checkpoint counts exceed capacity")
        for name in ("records", "counts", "requests", "available"):
            getattr(self, name).copy_(state[name])

    def memory_bytes(self):
        return sum(
            getattr(self, name).numel() * getattr(self, name).element_size()
            for name in ("records", "counts", "requests", "available")
        )
