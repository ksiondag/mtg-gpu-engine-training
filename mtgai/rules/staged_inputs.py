"""Event-time external choice tables; no gameplay state is restored here."""

from mtgai.rules import schema as abi
from mtgai.rules.announcements import normalize_announcement


def append_rows(batch, game, name, rows, width, counts):
    if not 0 <= game < batch.games or any(
        len(row) != width or any(type(x) is not int for x in row) for row in rows
    ):
        raise ValueError("Invalid external input rows")
    start = counts[game]
    end = start + len(rows)
    buffer = getattr(batch, name)
    if end > buffer.shape[1]:
        capacity = max(end, buffer.shape[1] * 2)
        expanded = buffer.new_zeros((batch.games, capacity, width))
        expanded[:, : buffer.shape[1]].copy_(buffer)
        setattr(batch, name, expanded)
        buffer = expanded
        setattr(
            batch,
            name[:-1] + "_capacity" if name != "payments" else "payment_capacity",
            capacity,
        )
    if rows:
        buffer[game, start:end] = batch.torch.tensor(
            rows, dtype=buffer.dtype, device=buffer.device
        )
    counts[game] = end
    return start


def announcement(batch, game, row, payments=(), restricted_spends=(), *, convoke=()):
    row = normalize_announcement(row)
    if any(
        len(p) != len(abi.PAYMENT_SOURCE) or any(type(x) is not int for x in p)
        for p in (*payments, *convoke)
    ):
        raise ValueError("Invalid payment input")
    if any(
        len(p) != len(abi.RESTRICTED_SPEND) or any(type(x) is not int for x in p)
        for p in restricted_spends
    ):
        raise ValueError("Invalid restricted payment input")
    row = list(row)
    if restricted_spends:
        row[abi.ANNOUNCEMENT["restricted_start"]] = append_rows(
            batch,
            game,
            "restricted_spends",
            restricted_spends,
            len(abi.RESTRICTED_SPEND),
            batch.restricted_spend_counts,
        )
        row[abi.ANNOUNCEMENT["restricted_count"]] = len(restricted_spends)
    if payments:
        row[abi.ANNOUNCEMENT["plan_start"]] = append_rows(
            batch,
            game,
            "payments",
            payments,
            len(abi.PAYMENT_SOURCE),
            batch.payment_counts,
        )
        row[abi.ANNOUNCEMENT["plan_count"]] = len(payments)
    if convoke:
        from mtgai.rules.convoke import contribution

        if any(list(p) != contribution(p[0], p[1], color=p[3]) for p in convoke):
            raise ValueError("Convoke rows cannot name an activated ability")
        row[abi.ANNOUNCEMENT["convoke_start"]] = append_rows(
            batch,
            game,
            "payments",
            convoke,
            len(abi.PAYMENT_SOURCE),
            batch.payment_counts,
        )
        row[abi.ANNOUNCEMENT["convoke_count"]] = len(convoke)
    index = append_rows(
        batch,
        game,
        "announcements",
        [row],
        len(abi.ANNOUNCEMENT),
        batch.announcement_counts,
    )
    batch.headers[game, abi.H["announcement_count"]] = batch.announcement_counts[game]
    return index


def declaration(batch, game, kind, player, rows):
    if (
        kind not in ("DECLARE_ATTACKERS", "DECLARE_BLOCKERS")
        or len(rows) > abi.DECLARATIONS
    ):
        raise ValueError("Invalid declaration input")
    if any(
        len(row) != abi.DECLARATION_WORDS or any(type(x) is not int for x in row)
        for row in rows
    ):
        raise ValueError("Invalid declaration rows")
    header = batch.headers[game].cpu().tolist()
    if header[abi.H["command"]] != header[abi.H["command_count"]]:
        raise ValueError("Pending commands still borrow the declaration table")
    if rows:
        batch.declarations[game, : len(rows)] = batch.torch.tensor(
            rows, dtype=batch.declarations.dtype, device=batch.declarations.device
        )
    batch.enqueue(game, [[abi.COMMAND[kind], 0, len(rows), player, 0]])
