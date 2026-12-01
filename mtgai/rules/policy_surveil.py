"""Derived whole-command legality for conditional atomic surveil decisions."""

from mtgai.rules import policy_schema as p


class SurveilInputs:
    def __init__(self, batch, module):
        self.batch, self.module = batch, module
        self.outcomes = batch.torch.zeros(
            (batch.games, p.LOOK_VARIANTS, 3),
            dtype=batch.torch.int32,
            device=batch.objects.device,
        )

    def prepare(self, meta, records, offers):
        b = self.batch
        b.module.launch(
            "rules_policy_look_query",
            [
                b.headers,
                b.objects,
                b.subscriptions,
                b.pending,
                b.stack,
                b.stats,
                b.effects,
                b.turn_objects,
                b.look_state,
                b.library_positions,
                b.library_position_banks,
                b.ability_templates,
                len(b.ability_templates),
                b.definitions,
                len(b.definitions),
                b.source_requirements,
                len(b.programs),
                b.source_lki,
                b.public_colors,
                len(b.public_colors),
                b.search_definitions,
                len(b.search_definitions),
                self.outcomes,
                b.games,
                b.slots,
            ],
            b.games,
        )
        self.module.launch(
            "policy_surveil_menu",
            [
                b.headers,
                b.objects,
                b.look_state,
                b.stack,
                self.outcomes,
                meta,
                records,
                offers,
                b.games,
                b.slots,
            ],
            b.games,
        )

    def memory_bytes(self):
        return self.outcomes.numel() * self.outcomes.element_size()
