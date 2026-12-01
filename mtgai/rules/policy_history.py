"""Leased exact public decision frames, independent of mutable simulator rows.

Training needs the inputs actually observed at collection time. Retaining these
frames avoids copying private worlds or rerunning rules during optimizer updates.
"""

from mtgai.rules.policy_lifecycle import device_vector, module, pointers, row_bytes


class FrameHistory:
    def __init__(self, frame, capacity):
        import torch

        if type(capacity) is not int or capacity < 1:
            raise ValueError("Positive history capacity required")
        self.capacity = capacity
        self.device = frame["status"].device
        self.games = len(frame["status"])
        for name in ("status", "errors", "seats"):
            value = frame[name]
            if (
                value.shape != (self.games,)
                or value.dtype != torch.int64
                or value.device != self.device
            ):
                raise ValueError("History requires a CUDA int64 vector: " + name)
        self.module = module(self.device.index)
        self.frames = {
            name: torch.zeros(
                (capacity, *value.shape[1:]), dtype=value.dtype, device=self.device
            )
            for name, value in frame.items()
        }
        self.ids = torch.zeros(capacity, dtype=torch.int64, device=self.device)
        self.leased = torch.zeros(capacity, dtype=torch.bool, device=self.device)
        self.next_id = torch.ones(1, dtype=torch.int64, device=self.device)
        self.slots = torch.empty(self.games, dtype=torch.int64, device=self.device)
        self.errors = torch.zeros(self.games, dtype=torch.int32, device=self.device)
        self._source_pointers = tuple(value.data_ptr() for value in frame.values())
        self._copy = pointers(
            [
                [value.data_ptr(), self.frames[name].data_ptr(), row_bytes(value)]
                for name, value in frame.items()
            ],
            self.device,
        )

        offset, descriptors = 0, []
        self._query_layout = []
        values = dict(self.frames)
        values["history_valid"] = torch.empty(
            (1,), dtype=torch.bool, device=self.device
        )
        values["history_errors"] = torch.empty(
            (1,), dtype=torch.int64, device=self.device
        )
        kinds = dict(status=1, errors=2, seats=3, history_valid=4, history_errors=5)
        for name, value in values.items():
            width = row_bytes(value)
            kind = kinds.get(name, 0)
            descriptors.append(
                [value.data_ptr() if kind < 4 else 0, width, offset, kind]
            )
            self._query_layout.append(
                (name, value.dtype, value.shape[1:], width, offset)
            )
            offset += (width + 7) // 8 * 8
        self._query_width = offset
        self._query = pointers(descriptors, self.device)

    def capture(self, frame, mask):
        import torch

        device_vector(
            mask,
            device=self.device,
            dtype=torch.bool,
            size=self.games,
            name="history mask",
        )
        if set(frame) != set(self.frames):
            raise ValueError("History observation schema changed")
        for name, value in frame.items():
            target = self.frames[name]
            if (
                value.shape != (self.games, *target.shape[1:])
                or value.dtype != target.dtype
                or value.device != self.device
                or not value.is_contiguous()
            ):
                raise ValueError("Invalid history frame tensor: " + name)
        addresses = tuple(value.data_ptr() for value in frame.values())
        if addresses != self._source_pointers:
            self._copy = pointers(
                [
                    [value.data_ptr(), self.frames[name].data_ptr(), row_bytes(value)]
                    for name, value in frame.items()
                ],
                self.device,
            )
            self._source_pointers = addresses
        result = torch.empty(self.games, dtype=torch.int64, device=self.device)
        self.module.launch(
            "lifecycle_capture",
            [
                mask,
                frame["status"],
                self.leased,
                self.ids,
                self.next_id,
                self.slots,
                result,
                self.errors,
                self.games,
                self.capacity,
            ],
            1,
            threads=1,
        )
        self.module.launch(
            "lifecycle_capture_copy",
            [
                self._copy,
                len(self.frames),
                self.slots,
                self.games,
            ],
            self.games * len(self.frames) * 128,
            threads=128,
        )
        return result

    def resolve(self, ids, mask):
        import torch

        n = ids.numel()
        device_vector(
            ids, device=self.device, dtype=torch.int64, size=n, name="history IDs"
        )
        device_vector(
            mask,
            device=self.device,
            dtype=torch.bool,
            size=n,
            name="history query mask",
        )
        # O(capacity + requests) storage, rather than an N-by-capacity match table.
        ordered, locations = self.ids.sort()
        at = torch.searchsorted(ordered, ids).clamp_max(self.capacity - 1)
        slots = locations[at]
        valid = mask & (ids > 0) & (ordered[at] == ids) & self.leased[slots]
        return slots, valid

    def observe(self, ids, mask):
        import torch

        slots, valid = self.resolve(ids, mask)
        n = len(ids)
        arena = torch.empty(
            n * self._query_width, dtype=torch.uint8, device=self.device
        )
        result = {
            name: arena[offset * n : offset * n + width * n]
            .view(dtype)
            .reshape(n, *shape)
            for name, dtype, shape, width, offset in self._query_layout
        }
        if n:
            self.module.launch(
                "lifecycle_query",
                [
                    self._query,
                    len(self._query_layout),
                    slots,
                    valid,
                    mask,
                    arena,
                    n,
                ],
                n * len(self._query_layout) * 128,
                threads=128,
            )
        return result

    def release(self, ids, mask):
        import torch

        slots, valid = self.resolve(ids, mask)
        ordered = torch.where(mask, ids, 0).sort().values
        count = torch.searchsorted(ordered, ids, right=True) - torch.searchsorted(
            ordered, ids
        )
        valid &= count == 1
        # Fixed-size scatter: an invalid request must not overwrite a valid lease.
        release = torch.zeros_like(self.leased, dtype=torch.int32)
        release.scatter_add_(0, slots, valid.to(torch.int32))
        self.leased &= release == 0
        return torch.where(mask & ~valid, 1012, 0)

    def state_dict(self):
        return dict(
            capacity=self.capacity,
            frames={k: v.cpu().clone() for k, v in self.frames.items()},
            ids=self.ids.cpu().clone(),
            leased=self.leased.cpu().clone(),
            next_id=self.next_id.cpu().clone(),
        )

    def load_state_dict(self, state):
        import torch

        if state.get("capacity") != self.capacity or set(state["frames"]) != set(
            self.frames
        ):
            raise ValueError("History checkpoint schema changed")
        pairs = [(self.frames[k], v) for k, v in state["frames"].items()]
        pairs += [(getattr(self, k), state[k]) for k in ("ids", "leased", "next_id")]
        for target, value in pairs:
            if (
                not isinstance(value, torch.Tensor)
                or value.shape != target.shape
                or value.dtype != target.dtype
            ):
                raise ValueError("History checkpoint tensor changed")
        ids, leased, next_id = (
            state["ids"].cpu(),
            state["leased"].cpu(),
            state["next_id"].cpu(),
        )
        live = ids[leased]
        if (
            not 0 < int(next_id[0]) < 2**63
            or bool((live <= 0).any())
            or live.unique().numel() != live.numel()
            or bool((live >= next_id[0]).any())
        ):
            raise ValueError("Invalid history checkpoint leases")
        for target, value in pairs:
            target.copy_(value)

    def memory_bytes(self):
        return sum(
            value.numel() * value.element_size()
            for value in [
                *self.frames.values(),
                self.ids,
                self.leased,
                self.next_id,
                self.slots,
                self.errors,
                self._query,
            ]
        ) + (
            0 if self._copy is None else self._copy.numel() * self._copy.element_size()
        )
