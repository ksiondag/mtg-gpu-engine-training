"""Native22 residual and next-contribution certificates, without payment choices."""

from mtgai.rules import schema as a


def query(
    batch,
    requests,
    players,
    transactions,
    *,
    payments=None,
    out=None,
    invoices=None,
    masks=None,
):
    """Return outcomes, residual invoices and per-source typed contribution masks.

    bit6 is a generic cost substitution, bits0..4 are current colored pips.
    Negative masks remain unknown. Transactions are zero for staged CAST probes
    and explicit live frame IDs for locked PAY_COST. No mana is generated.
    """
    torch, device = batch.torch, batch.objects.device
    count = requests.shape[1]
    if out is None:
        out = torch.empty((batch.games, count, 3), dtype=torch.int32, device=device)
    if invoices is None:
        invoices = torch.empty(
            (batch.games, count, 9), dtype=torch.int32, device=device
        )
    if masks is None:
        masks = torch.empty(
            (batch.games, count, batch.slots), dtype=torch.int32, device=device
        )
    for name, value, shape in (
        ("requests", requests, (batch.games, count, len(a.ANNOUNCEMENT))),
        ("players", players, (batch.games, count)),
        ("transactions", transactions, (batch.games, count)),
        ("outcomes", out, (batch.games, count, 3)),
        ("invoices", invoices, (batch.games, count, 9)),
        ("masks", masks, (batch.games, count, batch.slots)),
    ):
        if (
            value.shape != shape
            or value.dtype != torch.int32
            or value.device != device
            or not value.is_contiguous()
        ):
            raise ValueError("Invalid native convoke " + name)
    native = batch._native_arguments(
        0, **({} if payments is None else {"payments": payments})
    )
    batch.module.launch(
        "rules_query_announcements",
        native
        + [
            requests,
            players,
            out,
            out,
            invoices,
            1,
            masks,
            3,
            out,
            0,
            0,
            22,
            transactions,
            count,
            0,
            count,
            count,
        ],
        batch.games * count,
    )
    return out, invoices, masks
