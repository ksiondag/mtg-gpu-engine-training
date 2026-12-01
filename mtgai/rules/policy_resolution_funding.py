"""Explicit ordinary/resolution funding for mixed resident batches.

Context selection is device transport. Both contexts retain complete native
certificates, and neither changes native mode, chooser, source zone or targets.
"""

from types import SimpleNamespace

from mtgai.rules import policy_schema as p
from mtgai.rules import schema as a
from mtgai.rules.policy_mana import ORDINARY_FUNDING, FundingContext, PolicyFunding
from mtgai.rules.resolution_casting import compatible_routes, emit_resources
from mtgai.rules.spell_costs import (
    compatible_resolution_route_mask,
    resolution_funding_route_masks,
)


class ResolutionFunding(PolicyFunding):
    """Reuse admission independently, then retain the actual context per game."""

    def __init__(self, batch, module):
        super().__init__(batch, module)
        self.resolution_context = FundingContext(
            "pending-resolution-cast",
            emit_resources,
            compatible_routes,
            route_masks=compatible_resolution_route_mask,
            funding_masks=resolution_funding_route_masks,
        )
        self.context_masks = {}

    def prepare_resources(self, *, context=None):
        if context is not None:
            return super().prepare_resources(context=context)
        super().prepare_resources(context=ORDINARY_FUNDING)
        super().prepare_resources(context=self.resolution_context)

    def _mask(self, count):
        if count not in self.context_masks:
            b = self.batch
            self.context_masks[count] = SimpleNamespace(
                proposals=b.torch.empty(
                    (b.games, count, len(a.ANNOUNCEMENT)),
                    dtype=b.torch.int32,
                    device=b.objects.device,
                ),
                native=b.torch.empty(
                    (b.games, count, 3),
                    dtype=b.torch.int32,
                    device=b.objects.device,
                ),
            )
        return self.context_masks[count]

    def admit(
        self,
        proposals,
        players,
        staged,
        native_outcomes,
        invoices,
        *,
        context=None,
        **kwargs,
    ):
        if context is not None:
            return super().admit(
                proposals,
                players,
                staged,
                native_outcomes,
                invoices,
                context=context,
                **kwargs,
            )
        b = self.batch
        if proposals.ndim != 3 or not 1 <= proposals.shape[1] <= p.CAST_TARGET_CAPACITY:
            raise ValueError("Invalid bounded policy funding proposals")
        count = proposals.shape[1]
        # Mask transport executes before common admission. Validate its complete
        # reads first, preserving the underlying service's buffer contract.
        for name, value, shape, dtype in (
            (
                "proposals",
                proposals,
                (b.games, count, len(a.ANNOUNCEMENT)),
                b.torch.int32,
            ),
            ("players", players, (b.games, count), b.torch.int32),
            ("staged", staged, (b.games, count), b.torch.bool),
            ("native_outcomes", native_outcomes, (b.games, count, 3), b.torch.int32),
            ("invoices", invoices, (b.games, count, 9), b.torch.int32),
        ):
            if (
                value.shape != shape
                or value.dtype != dtype
                or value.device != b.objects.device
                or not value.is_contiguous()
            ):
                raise ValueError("Invalid policy funding " + name)
        mask = self._mask(count)
        banks = []
        for selected, funding_context in enumerate(
            (ORDINARY_FUNDING, self.resolution_context)
        ):
            self.module.launch(
                "policy_resolution_funding_mask",
                [
                    b.headers,
                    proposals,
                    native_outcomes,
                    mask.proposals,
                    mask.native,
                    b.games,
                    count,
                    selected,
                ],
                b.games * count,
            )
            banks.append(
                super().admit(
                    mask.proposals,
                    players,
                    staged,
                    mask.native,
                    invoices,
                    context=funding_context,
                    **kwargs,
                )
            )
        ordinary, resolution = banks
        self.module.launch(
            "policy_resolution_funding_merge",
            [
                b.headers,
                ordinary.retained,
                ordinary.retained_payments,
                ordinary.retained_rms,
                ordinary.retained_outcomes,
                ordinary.admissions,
                resolution.retained,
                resolution.retained_payments,
                resolution.retained_rms,
                resolution.retained_outcomes,
                resolution.admissions,
                b.games,
                count,
            ],
            b.games * count,
        )
        # The caller already owns this bank's lifetime by (count, bank_key).
        # Only the actual resolution game rows change; peers retain their
        # ordinary certificates. The context-specific resolution bank is intact.
        return ordinary

    def memory_bytes(self):
        return super().memory_bytes() + sum(
            value.numel() * value.element_size()
            for mask in self.context_masks.values()
            for value in vars(mask).values()
        )
