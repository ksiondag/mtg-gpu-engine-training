"""Exact native participant compatibility for current locked mana routes."""

from mtgai.rules import schema as a


def query(batch, routes, players, transactions, *, out=None):
    """Read-only route facts in an explicit live transaction; no affordability.

    Source/profile and frozen H3/sacrifice/discard/tap validation share the
    actual COMPLETE consumers. A positive permits this single immediate route,
    never a whole multi-route plan or a final completion. Query15 owns the latter.
    """
    torch, device = batch.torch, batch.objects.device
    if routes.ndim != 3 or routes.shape[0] != batch.games:
        raise ValueError("One locked native route bank per game required")
    count = routes.shape[1]
    if (
        not 1 <= count <= 65536
        or batch.games * count * len(a.ANNOUNCEMENT) > 2147483647
    ):
        raise ValueError("Locked route bank exceeds native capacity")
    if out is None:
        out = torch.empty((batch.games, count, 3), dtype=torch.int32, device=device)
    for name, value, shape in (
        ("routes", routes, (batch.games, count, len(a.ANNOUNCEMENT))),
        ("players", players, (batch.games, count)),
        ("transactions", transactions, (batch.games, 1)),
        ("outcomes", out, (batch.games, count, 3)),
    ):
        if (
            value.shape != shape
            or value.dtype != torch.int32
            or value.device != device
            or not value.is_contiguous()
        ):
            raise ValueError("Invalid locked route " + name)
    start, end = out.data_ptr(), out.data_ptr() + out.numel() * out.element_size()
    for value in (routes, players, transactions):
        first, last = (
            value.data_ptr(),
            value.data_ptr() + value.numel() * value.element_size(),
        )
        if start < last and first < end:
            raise ValueError("Locked route outcomes must not overlap inputs")
    batch.module.launch(
        "rules_query_announcements",
        batch._native_arguments(0)
        + [
            routes,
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
            17,
            transactions,
            1,
            0,
            count,
            count,
        ],
        batch.games * count,
    )
    return out
