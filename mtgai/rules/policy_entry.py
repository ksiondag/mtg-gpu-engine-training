"""Derived native pre-entry witness domain; no world reads on the host."""

from mtgai.rules import policy_schema as p


class EntryInputs:
    def __init__(self, batch, module):
        self.batch = batch
        self.module = module
        self.domain = batch.torch.empty(
            (batch.games, len(p.ENTRY_DOMAIN) + batch.slots * len(p.ENTRY_WITNESS)),
            dtype=batch.torch.int32,
            device=batch.objects.device,
        )

    def query(self):
        batch = self.batch
        batch.module.launch(
            "rules_policy_entry_behold_query",
            [
                batch.headers,
                batch.objects,
                batch.stats,
                batch.turn_objects,
                batch.stack,
                batch.definitions,
                len(batch.definitions),
                self.domain,
                batch.games,
                batch.slots,
            ],
            batch.games,
        )

    def prepare(self, meta, records, offers):
        self.query()
        batch = self.batch
        self.module.launch(
            "policy_entry_choice_menu",
            [
                batch.headers,
                batch.objects,
                batch.turn_objects,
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

    def memory_bytes(self):
        return self.domain.numel() * self.domain.element_size()


def cuda_contexts():
    """Bind retained return contexts to actual native producer PCs."""
    from mtgai.rules import schema as a
    from mtgai.rules.card_abilities import PROGRAMS

    returns = [
        pc
        for pc, (op, first, second) in enumerate(PROGRAMS)
        if op == a.OP["RETURN_TARGET_TAPPED"] and first == second == 0
    ]
    auras = [
        pc
        for pc, (op, first, second) in enumerate(PROGRAMS)
        if op == a.OP["RETURN_GRAVEYARD_NONLAND_PERMANENTS"] and first == second == 0
    ]
    return (
        "\n".join(
            (
                "__device__ bool policy_entry_return_pc(int pc) {",
                "    switch (pc) {",
                *(
                    line
                    for pc in returns
                    for line in (f"    case {pc}:", "        return true;")
                ),
                "    default:",
                "        return false;",
                "    }",
                "}",
                "__device__ bool policy_entry_grave_aura_pc(int pc) {",
                "    switch (pc) {",
                *(
                    line
                    for pc in auras
                    for line in (f"    case {pc}:", "        return true;")
                ),
                "    default:",
                "        return false;",
                "    }",
                "}",
            )
        )
        + "\n"
    )
