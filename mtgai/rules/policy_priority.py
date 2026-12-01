"""Device proposal/admission scratch for priority land inputs.

This is deliberately partial priority coverage, not a complete action enumerator.
The same scratch/query boundary will admit cast/activation proposals next.
"""

from mtgai.rules import schema as a
from mtgai.rules.announcement_query import query


class PriorityInputs:
    def __init__(self, batch, module):
        self.batch = batch
        self.module = module
        torch, device = batch.torch, batch.objects.device
        self.requests = torch.empty(
            (batch.games, batch.slots, len(a.ANNOUNCEMENT)),
            dtype=torch.int32,
            device=device,
        )
        self.players = torch.empty(
            (batch.games, batch.slots), dtype=torch.int32, device=device
        )
        self.staged = torch.zeros(
            (batch.games, batch.slots), dtype=torch.bool, device=device
        )
        self.outcomes = torch.empty(
            (batch.games, batch.slots, 3), dtype=torch.int32, device=device
        )

    def prepare(self, meta, offers):
        batch = self.batch
        self.module.launch(
            "policy_priority_requests",
            [
                batch.headers,
                batch.objects,
                batch.definitions,
                len(batch.definitions),
                self.requests,
                self.players,
                batch.games,
                batch.slots,
            ],
            batch.games * batch.slots,
        )
        query(batch, self.requests, self.players, self.staged, out=self.outcomes)
        self.module.launch(
            "policy_priority_menu",
            [
                batch.headers,
                self.requests,
                self.outcomes,
                meta,
                offers,
                batch.games,
                batch.slots,
            ],
            batch.games,
        )

    def memory_bytes(self):
        return sum(
            value.numel() * value.element_size()
            for value in (self.requests, self.players, self.staged, self.outcomes)
        )
