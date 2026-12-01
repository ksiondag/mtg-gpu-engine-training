"""Derived scalar-domain query scratch; ordinary native commands own mutations.

Integration requires rules_policy_scalar_query with the named SCALAR_DOMAIN ABI.
The six-word per-game result is recomputed before menus and selections, so it
has no checkpoint/reset memoization state.
"""

from mtgai.rules import policy_schema as p
from mtgai.rules.policy_creature_types import TypeInputs


class ScalarInputs:
    def __init__(self, batch, module):
        self.types = TypeInputs(batch, module)
        self.batch = batch
        self.module = module
        self.proliferate_history = batch.torch.zeros(
            (batch.games, 3), dtype=batch.torch.int32, device=batch.objects.device
        )
        self.domain = batch.torch.empty(
            (batch.games, len(p.SCALAR_DOMAIN)),
            dtype=batch.torch.int32,
            device=batch.objects.device,
        )

    def query(self):
        batch = self.batch
        batch.module.launch(
            "rules_policy_scalar_query",
            batch._native_arguments(0) + [self.domain],
            batch.games,
        )

        self.types.query()

    def prepare(self, meta, records, offers):
        batch = self.batch
        self.query()
        self.module.launch(
            "policy_scalar_menu",
            [
                batch.headers,
                batch.objects,
                batch.stack,
                self.domain,
                meta,
                records,
                offers,
                batch.games,
                batch.slots,
            ],
            batch.games,
        )

        self.module.launch(
            "policy_proliferate_menu",
            [
                batch.headers,
                batch.objects,
                batch.stack,
                batch.target_options,
                self.domain,
                self.proliferate_history,
                meta,
                records,
                offers,
                batch.games,
                batch.slots,
            ],
            batch.games,
        )

        self.module.launch(
            "policy_outside_menu",
            [
                batch.headers,
                batch.objects,
                batch.stack,
                batch.target_options,
                self.domain,
                meta,
                records,
                offers,
                batch.games,
                batch.slots,
            ],
            batch.games,
        )
        self.types.prepare(meta, records, offers)

    def memory_bytes(self):
        return (
            self.types.memory_bytes()
            + self.domain.numel() * self.domain.element_size()
            + self.proliferate_history.numel() * self.proliferate_history.element_size()
        )
