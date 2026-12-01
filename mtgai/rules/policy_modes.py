"""Derived modal-trigger eligibility; native command and query share preflight."""


class ModeInputs:
    def __init__(self, batch, module):
        self.batch, self.module = batch, module
        self.eligible = batch.torch.zeros(
            (batch.games, len(batch.spell_modes)),
            dtype=batch.torch.int8,
            device=batch.objects.device,
        )

    def prepare(self, meta, records, offers):
        b = self.batch
        b.module.launch(
            "rules_policy_mode_query",
            [
                b.headers,
                b.objects,
                b.stack,
                b.stats,
                b.spell_modes,
                len(b.spell_modes),
                b.definitions,
                len(b.definitions),
                b.public_colors,
                b.combat,
                b.turn_objects,
                self.eligible,
                b.games,
                b.slots,
            ],
            b.games * len(b.spell_modes),
        )
        self.module.launch(
            "policy_mode_menu",
            [
                b.headers,
                b.stack,
                b.spell_modes,
                len(b.spell_modes),
                self.eligible,
                meta,
                records,
                offers,
                b.games,
            ],
            b.games,
        )

    def memory_bytes(self):
        return self.eligible.numel() * self.eligible.element_size()
