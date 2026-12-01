"""Read-only additional-cost proposals; native rules own legality and disclosure.

The model's constructors use modes 58 (PAY_EXTRA/BEHOLD), 59 (CONFIRM branch)
and 60 (SELECT physical sacrifice). This module exposes candidate evidence only; it
must not publish a source/menu until every candidate has been funded separately.
"""

from dataclasses import dataclass

from mtgai.rules import schema as a
from mtgai.rules.announcement_query import INVOICE, query
from mtgai.rules.policy_capacity import CAST_TARGET_CAPACITY

SELECTOR = a.fields("request", "frozen_roles")


@dataclass(frozen=True)
class SpellCostDomain:
    """Independent rows: pay0, physical participant1..slots-1; all device-local."""

    outcomes: object
    invoices: object
    proposals: object


def domain(
    batch,
    requests,
    players,
    staged,
    selector,
    *,
    out=None,
    invoices=None,
    proposals=None,
    payments=None,
    requested_source=None,
):
    """Return native certified proposals/invoices without gameplay mutation.

    selector is int32[games,2] with a compact request row and a bitmask of actual
    prior target choices. Requests remain int32[games,N,ANNOUNCEMENT words]. A
    -1 request selector means unasked. Source/participant lifetimes, native
    waits and unknowns are never normalized. Missing witnesses are zero; refused
    invoices have generic=-1. Positive staged results prove cost eligibility,
    never affordability. Ordinary results require the supplied full payment.

    Each invoice belongs to exactly one proposal. An allocator must retain the
    selected participant, native consumption restrictions and compatible source
    lifetimes, then validate its whole chosen payment against ordinary native
    preflight. Only an aggregate of those funded branches proves source CAST.
    """
    torch, device = batch.torch, batch.objects.device
    if out is None:
        out = torch.empty(
            (batch.games, batch.slots, 3), dtype=torch.int32, device=device
        )
    if invoices is None:
        invoices = torch.empty(
            (batch.games, batch.slots, len(INVOICE)), dtype=torch.int32, device=device
        )
    if proposals is None:
        proposals = torch.empty(
            (batch.games, batch.slots, len(a.ANNOUNCEMENT)),
            dtype=torch.int32,
            device=device,
        )
    query(
        batch,
        requests,
        players,
        staged,
        out=out,
        invoices=invoices,
        choices=proposals,
        selected_spell_cost=(selector, SELECTOR["request"]),
        payments=payments,
        requested_source=requested_source,
    )
    return SpellCostDomain(out, invoices, proposals)


def compatible_routes(
    batch, proposals, players, routes, *, out=None, requested_source=None
):
    """Native selected cost compatibility, independent of affordability.

    proposals int32[games,N,ANNOUNCEMENT words] are already chosen candidate
    witnesses. routes int32[games,R,ANNOUNCEMENT words] are native emitted mana
    proposals. Results int32[games,N,R,3] contain accepted/error/mode. Unused
    proposal/route rows are neutral unaccepted/error0/current-mode, never a
    compatibility proof. Unknown facts stay explicit. Positive results mean one
    route leaves this selected spell cost or activation tap costs payable;
    activation results cover the maintained source/selected-tap guards only.
    They say nothing about target legality, sufficient mana or a joint plan. The allocator
    must retain native route emission errors and obtain a final full native
    payment certificate. No gameplay state or private disclosure changes here.
    """
    torch, device = batch.torch, batch.objects.device
    if (
        proposals.ndim != 3
        or routes.ndim != 3
        or proposals.shape[0] != batch.games
        or routes.shape[0] != batch.games
    ):
        raise ValueError(
            "One spell-cost proposal and route bank per native game required"
        )
    count, resources = proposals.shape[1], routes.shape[1]
    if (
        not 1 <= count <= CAST_TARGET_CAPACITY
        or not 1 <= resources <= 65536
        or batch.games * count * resources * 3 > 2147483647
    ):
        raise ValueError("Spell-cost route bank exceeds native capacity")
    if out is None:
        out = torch.empty(
            (batch.games, count, resources, 3), dtype=torch.int32, device=device
        )
    for name, value, shape in (
        ("proposals", proposals, (batch.games, count, len(a.ANNOUNCEMENT))),
        ("players", players, (batch.games, count)),
        ("routes", routes, (batch.games, resources, len(a.ANNOUNCEMENT))),
        ("outcomes", out, (batch.games, count, resources, 3)),
    ):
        if (
            value.shape != shape
            or value.dtype != torch.int32
            or value.device != device
            or not value.is_contiguous()
        ):
            raise ValueError("Invalid native spell-cost route " + name)
    out_start = out.data_ptr()
    out_end = out_start + out.numel() * out.element_size()
    for value in (proposals, players, routes):
        start = value.data_ptr()
        end = start + value.numel() * value.element_size()
        if out_start < end and start < out_end:
            raise ValueError("Spell-cost route outcomes must not overlap inputs")
    requested, requested_stride, requested_offset = out, 0, 0
    if requested_source is not None:
        if not isinstance(requested_source, tuple) or len(requested_source) != 2:
            raise ValueError("Invalid route requested-source contract")
        requested, requested_offset = requested_source
        if (
            requested.ndim != 2
            or requested.shape[0] != batch.games
            or requested.dtype != torch.int32
            or requested.device != device
            or not requested.is_contiguous()
            or type(requested_offset) is not int
            or not 0 <= requested_offset < requested.shape[1]
        ):
            raise ValueError("Invalid route requested-source lease")
        requested_stride = requested.shape[1]
    batch.module.launch(
        "rules_query_announcements",
        batch._native_arguments(0)
        + [
            proposals,
            players,
            out,  # Staged flags unused by this cost-only route.
            out,
            out,
            0,
            out,
            0,
            requested,
            requested_stride,
            requested_offset,
            14,  # AQ_SPELL_COST_ROUTE; independent of target/cost selection13.
            routes,
            resources * len(a.ANNOUNCEMENT),
            0,
            count,
            count * resources,
        ],
        batch.games * count * resources,
    )
    return out


def emit(batch, roots, players, *, proposals, outcomes, invoices, requested=None):
    """Compact every actual root's cost candidates using the shared native13 body.

    Capacity1..256 comes from proposals. outcomes has capacity+1 rows; its final
    row is count/error/mode, and any summary error invalidates exhaustive source
    admission. Uncertain branches are retained, never silently omitted. Root
    binding remains exact ANN_SLOT/INCARNATION/ABILITY. No gameplay mutation.
    """
    torch, device = batch.torch, batch.objects.device
    if roots.ndim != 3 or proposals.ndim != 3:
        raise ValueError("Native root and cost proposal banks required")
    count, capacity = roots.shape[1], proposals.shape[1]
    if not 1 <= count <= 256 or not 1 <= capacity <= 256:
        raise ValueError("Spell-cost emission capacity exceeds256")
    for name, value, shape in (
        ("roots", roots, (batch.games, count, len(a.ANNOUNCEMENT))),
        ("players", players, (batch.games, count)),
        ("proposals", proposals, (batch.games, capacity, len(a.ANNOUNCEMENT))),
        ("outcomes", outcomes, (batch.games, capacity + 1, 3)),
        ("invoices", invoices, (batch.games, capacity, len(INVOICE))),
    ):
        if (
            value.shape != shape
            or value.dtype != torch.int32
            or value.device != device
            or not value.is_contiguous()
        ):
            raise ValueError("Invalid native spell-cost emission " + name)
    guard, stride, offset = outcomes, 0, 0
    if requested is not None:
        guard, offset = requested
        if (
            guard.ndim != 2
            or guard.shape[0] != batch.games
            or guard.dtype != torch.int32
            or guard.device != device
            or not guard.is_contiguous()
            or type(offset) is not int
            or not 0 <= offset < guard.shape[1]
        ):
            raise ValueError("Invalid spell-cost emission scheduling lease")
        stride = guard.shape[1]
    for value in (roots, players, outcomes, invoices, guard):
        if (
            proposals.data_ptr()
            < value.data_ptr() + value.numel() * value.element_size()
            and value.data_ptr()
            < proposals.data_ptr() + proposals.numel() * proposals.element_size()
        ):
            raise ValueError("Spell-cost emission proposal output overlaps inputs")
    batch.module.launch(
        "rules_query_announcements",
        batch._native_arguments(0)
        + [
            roots,
            players,
            outcomes,
            outcomes,
            invoices,
            1,
            proposals,
            0,
            guard,
            stride,
            offset,
            16,
            outcomes,
            0,
            0,
            count,
            capacity + 1,
        ],
        batch.games * (capacity + 1),
    )
    return outcomes[:, -1]


FUNDING_COST_MASK = 20
RESOLUTION_FUNDING_COST_MASK = 21
FUNDING_DEMAND_MASK = 25
RESOLUTION_FUNDING_DEMAND_MASK = 26
FUNDING_DEMAND_HEADER = 2
FUNDING_DEMAND_LANES = 64


def compatible_route_mask(batch, proposals, players, routes, *, out=None):
    """Exact query14 cost/route facts, compacted in parallel to signed bytes.

    This is a funding transport, not an alternative legality implementation.
    Each native proposal/resource pair calls the maintained query14 consumer.
    ACTIVATE proposals and CAST physical Behold/sacrifice witnesses need a mask;
    unused pairs retain -1, as in the prior outcome0/error0 mask conversion.
    Other values are1 for accepted/error0,0 for COMMAND/STALE, otherwise-1.
    No combination proves full payment: ordinary native certification owns that.
    """
    return _compatible_route_mask(
        batch, proposals, players, routes, out, FUNDING_COST_MASK
    )


def compatible_resolution_route_mask(batch, proposals, players, routes, *, out=None):
    """Same compact transport using actual resolution query19's rule consumer.

    The caller chooses this context explicitly. No priority/mode rewriting or
    standalone pre-BEGIN mana activation is implied by a positive mask.
    """
    return _compatible_route_mask(
        batch, proposals, players, routes, out, RESOLUTION_FUNDING_COST_MASK
    )


def funding_route_masks(batch, proposals, players, routes, demand, *, out):
    """Private ordinary funding mask: initialize/read only current demand extent.

    ``policy_mana_compatibility_demand`` must freshly produce int32[g,N+2]
    demand. Its first words are selected proposal count and actual emitted route
    count, followed by ascending unique native-cost/context-accepted activation
    or spell physical-cost proposal indices. All emitted rows, including rejected/unknown
    routes, participate. Only those proposal/route bytes are written. The caller
    must retain the same proposals, native admissions and source summary until
    allocation finishes; the allocator reads no byte outside that exact extent.
    This is deliberately different from the public dense20 neutral=-1 contract.
    """
    return _compatible_route_mask(
        batch, proposals, players, routes, out, FUNDING_DEMAND_MASK, demand=demand
    )


def resolution_funding_route_masks(batch, proposals, players, routes, demand, *, out):
    """Same private demand contract using actual resolution consumer19."""
    return _compatible_route_mask(
        batch,
        proposals,
        players,
        routes,
        out,
        RESOLUTION_FUNDING_DEMAND_MASK,
        demand=demand,
    )


def _compatible_route_mask(
    batch, proposals, players, routes, out, query_kind, *, demand=None
):
    torch, device = batch.torch, batch.objects.device
    if (
        proposals.ndim != 3
        or routes.ndim != 3
        or proposals.shape[0] != batch.games
        or routes.shape[0] != batch.games
    ):
        raise ValueError(
            "One compact funding proposal and route bank per game required"
        )
    count, resources = proposals.shape[1], routes.shape[1]
    if (
        not 1 <= count <= CAST_TARGET_CAPACITY
        or not 1 <= resources <= 65536
        or batch.games * count * resources * 3 > 2147483647
        or batch.games * count * len(a.ANNOUNCEMENT) > 2147483647
        or batch.games * resources * len(a.ANNOUNCEMENT) > 2147483647
    ):
        raise ValueError("Compact funding route bank exceeds native capacity")
    if out is None:
        out = torch.empty(
            (batch.games, count, resources), dtype=torch.int8, device=device
        )
    for name, value, shape, dtype in (
        (
            "proposals",
            proposals,
            (batch.games, count, len(a.ANNOUNCEMENT)),
            torch.int32,
        ),
        ("players", players, (batch.games, count), torch.int32),
        ("routes", routes, (batch.games, resources, len(a.ANNOUNCEMENT)), torch.int32),
        ("mask", out, (batch.games, count, resources), torch.int8),
    ):
        if (
            value.shape != shape
            or value.dtype != dtype
            or value.device != device
            or not value.is_contiguous()
        ):
            raise ValueError("Invalid compact funding route " + name)
    inputs = (proposals, players, routes)
    if demand is not None:
        if batch.games * FUNDING_DEMAND_LANES > 2147483647:
            raise ValueError("Private funding lane grid exceeds native capacity")
        if (
            demand.shape != (batch.games, count + FUNDING_DEMAND_HEADER)
            or demand.dtype != torch.int32
            or demand.device != device
            or not demand.is_contiguous()
        ):
            raise ValueError("Invalid private funding demand")
        inputs += (demand,)
    start, end = out.data_ptr(), out.data_ptr() + out.numel() * out.element_size()
    for value in inputs:
        first = value.data_ptr()
        last = first + value.numel() * value.element_size()
        if start < last and first < end:
            raise ValueError("Compact funding masks must not overlap inputs")
    batch.module.launch(
        "rules_query_announcements",
        batch._native_arguments(0)
        + [
            proposals,
            players,
            out,  # Compact dispatch never reads generic staged flags.
            out,  # Compact dispatch returns before generic int32 outcome access.
            out,
            0,
            out,  # Only this int8 output transport is written.
            0,
            out if demand is None else demand,
            0 if demand is None else count + FUNDING_DEMAND_HEADER,
            0,
            query_kind,
            routes,
            resources * len(a.ANNOUNCEMENT),
            0,
            count,
            count * resources if demand is None else FUNDING_DEMAND_LANES,
        ],
        batch.games * (count * resources if demand is None else FUNDING_DEMAND_LANES),
    )
    return out
