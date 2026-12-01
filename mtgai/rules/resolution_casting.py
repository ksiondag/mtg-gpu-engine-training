"""Actual resolution-cast planning queries; no synthetic priority or hand origin.

A positive resource is a prospective native payment bundle, never a standalone
activation before BEGIN. Full ordinary announcement owns funded acceptance.
"""

from mtgai.rules import schema as a
from mtgai.rules.announcement_query import MANA
from mtgai.rules.policy_capacity import CAST_TARGET_CAPACITY

RESOURCE_ROUTE = 18
COMPATIBILITY_ROUTE = 19


def _tensor(value, shape, batch, name):
    if (
        value.shape != shape
        or value.dtype != batch.torch.int32
        or value.device != batch.objects.device
        or not value.is_contiguous()
    ):
        raise ValueError("Invalid resolution-cast " + name)


def _separate(outputs, inputs):
    ranges = []
    for value in outputs:
        start = value.data_ptr()
        stop = start + value.numel() * value.element_size()
        for first, last in ranges:
            if start < last and first < stop:
                raise ValueError("Resolution-cast output buffers must not overlap")
        ranges.append((start, stop))
    for value in inputs:
        start = value.data_ptr()
        stop = start + value.numel() * value.element_size()
        if any(start < last and first < stop for first, last in ranges):
            raise ValueError("Resolution-cast outputs must not overlap inputs")


def emit_resources(
    batch, requests, players, *, outcomes=None, facts=None, summary=None
):
    """AQ18 complete prospective bundles for the actual CHOICE_PLAYER.

    Buffers are int32: requests[g,R,ANN], players[g,R], outcomes[g,R,3],
    facts[g,R,5], summary[g,3]. Facts use the existing MANA vocabulary. Summary
    count includes rejected candidates; summary error/capacity is never ignored.
    This does not change M_OBJECT_CHOICE, the parent or any source lifetime.
    Current priority has no bearing on the resolution chooser. A returned route
    may supply an admission witness only after full native CAST certification.
    Actual FLOAT/PAY must use the real post-BEGIN window and locked validators.
    """
    torch, device = batch.torch, batch.objects.device
    if requests.ndim != 3 or requests.shape[0] != batch.games:
        raise ValueError("One resolution resource bank per game required")
    capacity = requests.shape[1]
    if (
        not 1 <= capacity <= 65536
        or batch.games * capacity * len(a.ANNOUNCEMENT) > 2147483647
    ):
        raise ValueError("Resolution resource capacity exceeds native bounds")
    if outcomes is None:
        outcomes = torch.empty(
            (batch.games, capacity, 3), dtype=torch.int32, device=device
        )
    if facts is None:
        facts = torch.empty(
            (batch.games, capacity, len(MANA)), dtype=torch.int32, device=device
        )
    if summary is None:
        summary = torch.empty((batch.games, 3), dtype=torch.int32, device=device)
    for name, value, shape in (
        ("requests", requests, (batch.games, capacity, len(a.ANNOUNCEMENT))),
        ("players", players, (batch.games, capacity)),
        ("outcomes", outcomes, (batch.games, capacity, 3)),
        ("facts", facts, (batch.games, capacity, len(MANA))),
        ("summary", summary, (batch.games, 3)),
    ):
        _tensor(value, shape, batch, name)
    _separate((requests, players, outcomes, facts, summary), ())
    batch.module.launch(
        "rules_query_announcements",
        batch._native_arguments(0)
        + [
            requests,
            players,
            outcomes,
            outcomes,
            summary,
            0,
            facts,
            0,
            outcomes,
            0,
            0,
            RESOURCE_ROUTE,
            outcomes,
            0,
            0,
            capacity,
            capacity,
        ],
        batch.games * capacity,
    )
    return outcomes, facts, summary


def compatible_routes(batch, proposals, players, routes, *, out=None):
    """AQ19 actual resolution source/cost compatibility, independent of funding.

    proposals[g,N,ANN], players[g,N], routes[g,R,ANN] produce [g,N,R,3]. Each
    native row validates its actual pending source and selected additional cost
    against one exact prospective route. No target/total-affordability claim is
    made. Unknown/unsupported facts stay native failures, never no-mana verdicts.
    Zero-kind proposal/route rows are neutral unaccepted/error0/current-mode.
    """
    torch, device = batch.torch, batch.objects.device
    if (
        proposals.ndim != 3
        or routes.ndim != 3
        or proposals.shape[0] != batch.games
        or routes.shape[0] != batch.games
    ):
        raise ValueError("One resolution proposal and route bank per game required")
    count, resources = proposals.shape[1], routes.shape[1]
    if (
        not 1 <= count <= CAST_TARGET_CAPACITY
        or not 1 <= resources <= 65536
        or batch.games * count * resources * 3 > 2147483647
        or batch.games * resources * len(a.ANNOUNCEMENT) > 2147483647
        or batch.games * count * len(a.ANNOUNCEMENT) > 2147483647
    ):
        raise ValueError("Resolution compatibility bank exceeds native bounds")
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
        _tensor(value, shape, batch, name)
    _separate((out,), (proposals, players, routes))
    batch.module.launch(
        "rules_query_announcements",
        batch._native_arguments(0)
        + [
            proposals,
            players,
            out,
            out,
            out,
            0,
            out,
            0,
            out,
            0,
            0,
            COMPATIBILITY_ROUTE,
            routes,
            resources * len(a.ANNOUNCEMENT),
            0,
            count,
            count * resources,
        ],
        batch.games * count * resources,
    )
    return out
