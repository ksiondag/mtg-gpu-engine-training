"""Exact read-only native COMPLETE preflight with a transaction and actual RMS."""

from mtgai.rules import schema as a


def query(
    batch,
    requests,
    players,
    transactions,
    *,
    out=None,
    restricted_spends=None,
    payments=None,
):
    """Preflight one actual PAY_COST per game without committing gameplay.

    The native consumer shares envelope, mana, selected cost and capacity checks.
    Deferred Behold is checked after mana and never revealed here. No ANN_PLAN
    bypass is admitted. Refusals preserve native error/mode, not invented facts.
    """
    torch, device = batch.torch, batch.objects.device
    if out is None:
        out = torch.empty((batch.games, 1, 3), dtype=torch.int32, device=device)
    for name, value, shape in (
        ("requests", requests, (batch.games, 1, len(a.ANNOUNCEMENT))),
        ("players", players, (batch.games, 1)),
        ("transactions", transactions, (batch.games, 1)),
        ("outcomes", out, (batch.games, 1, 3)),
    ):
        if (
            value.shape != shape
            or value.dtype != torch.int32
            or value.device != device
            or not value.is_contiguous()
        ):
            raise ValueError("Invalid device locked completion " + name)
    native = batch._native_arguments(
        0, payments=payments, restricted_spends=restricted_spends
    )
    batch.module.launch(
        "rules_query_announcements",
        native
        + [
            requests,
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
            15,  # AQ_LOCKED_COMPLETE; explicit transaction transport.
            transactions,
            1,
            0,
            1,
            1,
        ],
        batch.games,
    )
    return out
