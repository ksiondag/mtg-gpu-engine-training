"""Native locked PAY_COST context with an explicit transaction lease.

This exposes current eligible amounts, without selecting or paying any cost.
"""

from mtgai.rules import schema as a
from mtgai.rules.announcement_query import CONSUMPTION


def query(batch, requests, players, transactions, *, out=None, facts=None):
    """Return (outcomes, facts) for one locked PAY_COST proposal per game.

    Requests int32[games,1,ANNOUNCEMENT words], players/transactions
    int32[games,1], outcomes int32[games,1,3], facts
    int32[games,1,CONSUMPTION words]. All buffers are contiguous and device-local.
    The caller supplies its expected transaction, not an implicitly trusted
    current header value. Empty request rows retain unused neutral outcomes.
    Facts are all -1 on a refused/unavailable context. Acceptance validates the
    same native completion envelope/profile guards and current resource view;
    it does not validate affordability, allocate lots, or commit completion.
    """
    torch, device = batch.torch, batch.objects.device
    if out is None:
        out = torch.empty((batch.games, 1, 3), dtype=torch.int32, device=device)
    if facts is None:
        facts = torch.empty(
            (batch.games, 1, len(CONSUMPTION)), dtype=torch.int32, device=device
        )
    for name, value, shape in (
        ("requests", requests, (batch.games, 1, len(a.ANNOUNCEMENT))),
        ("players", players, (batch.games, 1)),
        ("transactions", transactions, (batch.games, 1)),
        ("outcomes", out, (batch.games, 1, 3)),
        ("facts", facts, (batch.games, 1, len(CONSUMPTION))),
    ):
        if (
            value.shape != shape
            or value.dtype != torch.int32
            or value.device != device
            or not value.is_contiguous()
        ):
            raise ValueError("Invalid device locked consumption " + name)
    batch.module.launch(
        "rules_query_announcements",
        batch._native_arguments(0)
        + [
            requests,
            players,
            out,
            out,
            out,
            0,
            facts,
            2,
            out,
            0,
            0,
            11,  # AQ_LOCKED_MANA_CONSUMPTION; no other choice expansion.
            transactions,
            1,
            0,
            1,
            1,
        ],
        batch.games,
    )
    return out, facts
