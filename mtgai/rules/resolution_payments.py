"""Typed readonly native R1/R2 resource and exact actual-payment queries."""

from mtgai.rules import schema as a

RESOURCE = a.fields(
    "count",
    "error",
    "mode",
    "amount",
    "player",
    "source",
    "incarnation",
    "transaction",
    "request",
    "command",
)
WORDS = len(RESOURCE) + 33


def query_capacity(slots):
    """Native option rows, independent of the compact policy offer capacity.

    Nonmana queries use decline0, confirm1 and slot+1. Keep the historical
    256-row workspace valid on small boards, including one-row prefix guards.
    """
    return max(256, slots + 1)


def resources(batch, requests, players, outcomes, facts, domain):
    capacity = requests.shape[1]
    _validate(
        batch,
        (
            ("requests", requests, (batch.games, capacity, len(a.ANNOUNCEMENT))),
            ("players", players, (batch.games, capacity)),
            ("outcomes", outcomes, (batch.games, capacity, 3)),
            ("facts", facts, (batch.games, capacity, 5)),
            ("domain", domain, (batch.games, WORDS)),
        ),
    )
    if not 1 <= capacity <= 65536:
        raise ValueError("Bounded resolution resource capacity required")
    batch.module.launch(
        "rules_query_announcements",
        batch._native_arguments(0)
        + [
            requests,
            players,
            outcomes,
            outcomes,
            domain,
            0,
            facts,
            0,
            outcomes,
            0,
            0,
            23,
            outcomes,
            0,
            0,
            capacity,
            capacity,
        ],
        batch.games * capacity,
    )
    return domain


def preflight(
    batch, requests, players, commands, outcomes, payments, *, restricted_spends=None
):
    count = requests.shape[1]
    _validate(
        batch,
        (
            ("requests", requests, (batch.games, count, len(a.ANNOUNCEMENT))),
            ("players", players, (batch.games, count)),
            ("commands", commands, (batch.games, count, a.COMMAND_WORDS)),
            ("outcomes", outcomes, (batch.games, count, 3)),
        ),
    )
    if restricted_spends is not None:
        _validate(
            batch,
            (
                (
                    "restricted_spends",
                    restricted_spends,
                    (
                        batch.games,
                        count * a.RESTRICTED_MANA_LOTS,
                        len(a.RESTRICTED_SPEND),
                    ),
                ),
            ),
        )
    if not 1 <= count <= query_capacity(batch.slots):
        raise ValueError("Bounded actual resolution payment rows required")
    batch.module.launch(
        "rules_query_announcements",
        batch._native_arguments(
            0, payments=payments, restricted_spends=restricted_spends
        )
        + [
            requests,
            players,
            outcomes,
            outcomes,
            outcomes,
            0,
            outcomes,
            0,
            outcomes,
            0,
            0,
            24,
            commands,
            count * a.COMMAND_WORDS,
            0,
            count,
            count,
        ],
        batch.games * count,
    )
    return outcomes


def _validate(batch, rows):
    for name, value, shape in rows:
        if (
            value.shape != shape
            or value.dtype != batch.torch.int32
            or value.device != batch.objects.device
            or not value.is_contiguous()
        ):
            raise ValueError("Invalid native resolution payment " + name)


NONMANA_PREFIX = a.fields(
    "count",
    "slot0",
    "incarnation0",
    "slot1",
    "incarnation1",
    "slot2",
    "incarnation2",
    "active",
)


def nonmana_options(batch, requests, players, commands, outcomes, payments, prefix):
    """Produce typed actual option completions for an explicit selected prefix."""
    count = requests.shape[1]
    _validate(
        batch,
        (
            ("requests", requests, (batch.games, count, len(a.ANNOUNCEMENT))),
            ("players", players, (batch.games, count)),
            ("commands", commands, (batch.games, count, a.COMMAND_WORDS)),
            ("outcomes", outcomes, (batch.games, count, 3)),
            ("payments", payments, (batch.games, count * 31, len(a.PAYMENT_SOURCE))),
            ("prefix", prefix, (batch.games, len(NONMANA_PREFIX))),
        ),
    )
    if not 1 <= count <= query_capacity(batch.slots):
        raise ValueError("Bounded native nonmana option rows required")
    batch.module.launch(
        "rules_query_announcements",
        batch._native_arguments(0)
        + [
            requests,
            players,
            outcomes,
            outcomes,
            commands,
            0,
            payments,
            0,
            prefix,
            len(NONMANA_PREFIX),
            NONMANA_PREFIX["active"],
            27,
            prefix,
            len(NONMANA_PREFIX),
            0,
            count,
            count,
        ],
        batch.games * count,
    )
    return outcomes
