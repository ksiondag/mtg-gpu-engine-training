"""Native bundled mana resources; no policy selection or affordability solver.

A source lifetime can supply at most one of its returned profile/color routes.
Accepted rows certify independent activation only, not a joint payment witness.
"""

from mtgai.rules import schema as a
from mtgai.rules.announcement_query import MANA

OUTCOME = a.fields("accepted", "error", "mode")
SUMMARY = a.fields("count", "error", "mode")


def emit(batch, requests, players, *, outcomes=None, facts=None, summary=None):
    """Return (outcomes, facts, summary) for caller-owned activation proposals.

    int32 contiguous tensors: requests [games, capacity, ANNOUNCEMENT words],
    players [games, capacity], outcomes [games, capacity, 3], facts
    [games, capacity, MANA words], summary [games, 3]. Capacity is explicit and
    bounded at65536; exhaustion is an error, never an exhaustive truncated view.
    summary.error must be checked before claiming completeness. summary.count
    includes rejected native proposals; inspect each ordinary outcome before
    consuming its production. Unavailable facts.color=-1, unused request.kind=0.

    Every row is one activation bundle: amount in its selected color plus
    independent unrestricted red_bonus. Base restriction and sacrifice are exact
    native facts. (request.slot, request.incarnation) groups mutually exclusive
    alternatives across all printed/granted profiles and colors. Neither rows
    nor amounts are independent reusable taps. Requests preserve the producing
    pre-cost lifetime even when ordinary execution sacrifices the source.
    This view carries no statement about compatibility with reserved action
    costs, consumption-context permissions, floating-lot allocations or model
    operand parity. Those remain native payment/announcement responsibilities.
    """
    torch, device = batch.torch, batch.objects.device
    if requests.ndim != 3 or requests.shape[0] != batch.games:
        raise ValueError("One mana-resource request batch per native game required")
    capacity = requests.shape[1]
    if not 1 <= capacity <= 65536 or batch.games * capacity > 2147483647:
        raise ValueError("Mana-resource capacity must be between one and 65536")
    if outcomes is None:
        outcomes = torch.empty(
            (batch.games, capacity, len(OUTCOME)), dtype=torch.int32, device=device
        )
    if facts is None:
        facts = torch.empty(
            (batch.games, capacity, len(MANA)), dtype=torch.int32, device=device
        )
    if summary is None:
        summary = torch.empty(
            (batch.games, len(SUMMARY)), dtype=torch.int32, device=device
        )
    for name, value, shape in (
        ("requests", requests, (batch.games, capacity, len(a.ANNOUNCEMENT))),
        ("players", players, (batch.games, capacity)),
        ("outcomes", outcomes, (batch.games, capacity, len(OUTCOME))),
        ("facts", facts, (batch.games, capacity, len(MANA))),
        ("summary", summary, (batch.games, len(SUMMARY))),
    ):
        if (
            value.shape != shape
            or value.dtype != torch.int32
            or value.device != device
            or not value.is_contiguous()
        ):
            raise ValueError("Invalid device mana-resource " + name)
    batch.module.launch(
        "rules_query_announcements",
        batch._native_arguments(0)
        + [
            requests,
            players,
            outcomes,  # Staged flags unused on the native resource route.
            outcomes,
            summary,  # Separate emission summary; no invoice capture.
            0,
            facts,
            0,
            outcomes,
            0,
            0,
            10,  # AQ_MANA_RESOURCES, distinct from ordinary query/grant routes.
            outcomes,
            0,
            0,
            capacity,
            capacity,
        ],
        batch.games * capacity,
    )
    return outcomes, facts, summary
