"""Opt-in derived bundled funding witnesses, certified by native ANNOUNCE.

No policy menu or model choice is changed. Locked candidates are not certified
here: actual FLOAT transitions must precede a native PAY_COST completion proof.
"""

from functools import lru_cache
from pathlib import Path

from mtgai.rules import policy_schema as p
from mtgai.rules import schema as a
from mtgai.rules.announcement_query import CONSUMPTION, INVOICE, query
from mtgai.rules.mana_resources import emit
from mtgai.rules.policy_capacity import CAST_TARGET_CAPACITY

STATUS = dict(INCOMPLETE=-1, NO_MATCH=0, FOUND=1)
REASON = dict(
    OK=0,
    BAD_INPUT=1,
    UNKNOWN=2,
    BUDGET=3,
    NATIVE_ADMISSION=4,
    RESOURCE_VIEW=5,
    RMS_CAPACITY=6,
    NATIVE_REFUSAL=7,
    PAYABLE_VIEW=8,
)
RESULT = a.fields("status", "nodes", "reason")
UNIT = a.fields("color", "route", "lot", "bonus")


def source():
    """Standalone derived module; unchanged native invoice-mask producer."""
    directory = Path(__file__).parent / "cuda"
    return (
        a.cuda_definitions()
        + f"\n#define POLICY_COST_UNITS {p.COST_UNITS}\n"
        + f"#define BUNDLE_CONTEXT_WORDS {len(CONSUMPTION)}\n"
        + "\n".join(
            f'\n#line 1 "rules/{name}"\n' + (directory / name).read_text()
            for name in (
                "policy_funding.cu",
                "bundled_funding.cuh",
                "bundled_funding.cu",
            )
        )
    )


@lru_cache(maxsize=4)
def module(device):
    import torch

    from mtgai.cuda.module import KernelModule

    with torch.cuda.device(device):
        return KernelModule(source())


class BundleFunding:
    """Private scratch for selected ordinary CAST/nonmana ACTIVATE proposals.

    prepare returns results [games,proposals,RESULT words]. FOUND requires the
    full ordinary native witness query to accept; math alone is a candidate.
    NO_MATCH is an exhaustive known resource result. Unknown, bounds and a
    refused mathematical candidate remain INCOMPLETE. Inspect native_outcomes
    for exact native refusal/wait. This service chooses existence witnesses,
    never actual model payments, source activations or restricted allocations.
    """

    def __init__(
        self, batch, proposal_count, *, source_capacity=None, funding_module=None
    ):
        if (
            type(proposal_count) is not int
            or not 1 <= proposal_count <= CAST_TARGET_CAPACITY
            or not 1 <= batch.slots <= p.PHYSICAL_CAPACITY
        ):
            raise ValueError("Invalid bounded funding proposal/physical capacity")
        capacity = batch.slots * 6 if source_capacity is None else source_capacity
        if (
            type(capacity) is not int
            or not 1 <= capacity <= 65536
            or batch.games * capacity * len(a.ANNOUNCEMENT) > 2147483647
            or batch.games * proposal_count * p.COST_UNITS * len(UNIT) > 2147483647
        ):
            raise ValueError("Invalid funding source proposal capacity")
        self.batch, self.count, self.capacity = batch, proposal_count, capacity
        self.module = (
            module(batch.objects.device.index)
            if funding_module is None
            else funding_module
        )
        torch, device = batch.torch, batch.objects.device

        def tensor(*shape, dtype=None):
            return torch.empty(
                (batch.games, *shape),
                dtype=torch.int32 if dtype is None else dtype,
                device=device,
            )

        self.source_requests = tensor(capacity, len(a.ANNOUNCEMENT))
        self.source_players = tensor(capacity)
        self.source_outcomes = tensor(capacity, 3)
        self.source_facts = tensor(capacity, 5)
        self.source_summary = tensor(3)
        self.cost_outcomes = tensor(proposal_count, 3)
        self.invoices = tensor(proposal_count, len(INVOICE))
        self.context_outcomes = tensor(proposal_count, 3)
        self.contexts = tensor(proposal_count, len(CONSUMPTION))
        self.witnesses = tensor(proposal_count, len(a.ANNOUNCEMENT))
        self.payments = tensor(proposal_count * p.COST_UNITS, len(a.PAYMENT_SOURCE))
        self.restricted_spends = tensor(
            proposal_count * a.RESTRICTED_MANA_LOTS, len(a.RESTRICTED_SPEND)
        )
        self.math = tensor(proposal_count, len(RESULT))
        self.units = tensor(proposal_count, p.COST_UNITS, len(UNIT))
        self.native_outcomes = tensor(proposal_count, 3)
        self.results = tensor(proposal_count, len(RESULT))
        self.ordinary = torch.zeros(
            (batch.games, proposal_count), dtype=torch.bool, device=device
        )

    def prepare(self, proposals, players, staged, *, max_nodes=4096):
        """Run device-only admission, resource matching and full native proof.

        Caller selected every target/cost participant; initial proposals select
        no mana amounts, source plans, convoke or restricted allocation. Existing
        native admission remains authoritative. Staged flags are per proposal:
        genuine zero-cost ordinary activations use False, not staged loyalty.
        Source enumeration or search limits yield INCOMPLETE without truncation.
        NO_MATCH covers the supplied native payable invoice, without convoke
        substitution. Native capture includes actual any-type permission, so
        source zone alone does not make that resource negative incomplete.
        No legality verdict or optional-cost completion is implied.
        All referenced arrays remain available for explicit diagnostic export.
        """
        b = self.batch
        if type(max_nodes) is not int or not 1 <= max_nodes <= 2147483647:
            raise ValueError("Positive bounded funding node budget required")
        for name, value, shape, dtype in (
            (
                "proposals",
                proposals,
                (b.games, self.count, len(a.ANNOUNCEMENT)),
                b.torch.int32,
            ),
            ("players", players, (b.games, self.count), b.torch.int32),
            ("staged", staged, (b.games, self.count), b.torch.bool),
        ):
            if (
                value.shape != shape
                or value.dtype != dtype
                or value.device != b.objects.device
                or not value.is_contiguous()
            ):
                raise ValueError("Invalid device bundled funding " + name)
        emit(
            b,
            self.source_requests,
            self.source_players,
            outcomes=self.source_outcomes,
            facts=self.source_facts,
            summary=self.source_summary,
        )
        query(
            b,
            proposals,
            players,
            staged,
            out=self.cost_outcomes,
            invoices=self.invoices,
        )
        query(
            b,
            proposals,
            players,
            staged,
            out=self.context_outcomes,
            consumption=self.contexts,
        )
        self.module.launch(
            "rules_fund_bundles",
            [
                proposals,
                self.cost_outcomes,
                self.invoices,
                self.context_outcomes,
                self.contexts,
                self.source_requests,
                self.source_outcomes,
                self.source_facts,
                self.source_summary,
                self.witnesses,
                self.payments,
                self.restricted_spends,
                self.math,
                self.units,
                b.games,
                self.count,
                self.capacity,
                b.slots,
                max_nodes,
                self.ordinary,  # Disabled optional compatibility/exclusion.
                self.math,
                0,
                0,
                self.math,  # Disabled convoke masks; exact kernel ABI still bound.
                self.math,
                b.objects,
                0,
            ],
            b.games * self.count,
        )
        query(
            b,
            self.witnesses,
            players,
            self.ordinary,
            out=self.native_outcomes,
            payments=self.payments,
            restricted_spends=self.restricted_spends,
        )
        self.module.launch(
            "rules_certify_bundle_funding",
            [self.math, self.native_outcomes, self.results, b.games * self.count],
            b.games * self.count,
        )
        return self.results
