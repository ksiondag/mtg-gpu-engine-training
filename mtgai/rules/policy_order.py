"""Derived ORDER eligibility from the exact native command preflight."""

from mtgai.rules import schema as a


class OrderInputs:
    def __init__(self, batch, module):
        self.batch, self.module = batch, module
        self.eligible = batch.torch.zeros(
            (batch.games, a.QUEUE), dtype=batch.torch.bool, device=batch.objects.device
        )

    def prepare(self, meta, offers):
        b = self.batch
        b.module.launch(
            "rules_policy_order_query",
            [b.headers, b.pending, self.eligible, b.games],
            b.games * a.QUEUE,
        )
        self.module.launch(
            "policy_order_menu",
            [b.headers, b.pending, self.eligible, meta, offers, b.games],
            b.games,
        )

    def memory_bytes(self):
        return self.eligible.numel() * self.eligible.element_size()
