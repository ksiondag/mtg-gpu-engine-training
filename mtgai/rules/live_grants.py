"""Native live-grant proposals, independent of printed recipient definitions.

Emission answers applicability only. Ordinary announcement query/commit retain
all timing, cost, target and source-lifetime authority. Profile indices are native
transport identities and must never be used as model ability ordinals.
"""

from mtgai.rules import schema as a

RESULT = a.fields("profile_plus_one", "error", "mode")


def emit(batch, requests, players, *, out=None):
    """Fill compact actual-recipient proposals from native live subscriptions.

    requests: contiguous int32 (games, capacity, ANNOUNCEMENT words).
    players: contiguous int32 (games, capacity), actual priority recipient actor.
    out: contiguous int32 (games, capacity, RESULT words). Zero profile is unused;
    otherwise subtract one for the immutable native catalog profile index. Error
    lives in row0 and is mandatory to check before consuming ANY result. Capacity
    exhaustion and unknown membership are explicit, never silent truncation.
    This is a separate emission contract, not query's accepted/error/mode result.
    No gameplay state, model input, source printing or ability ordinal is invented.
    """
    torch, device = batch.torch, batch.objects.device
    if requests.ndim != 3 or requests.shape[0] != batch.games:
        raise ValueError("One live-grant request batch per native game required")
    capacity = requests.shape[1]
    if not 1 <= capacity <= 256:
        raise ValueError("Live-grant capacity must be between one and 256")
    if out is None:
        out = torch.empty(
            (batch.games, capacity, len(RESULT)), dtype=torch.int32, device=device
        )
    for name, value, shape in (
        ("requests", requests, (batch.games, capacity, len(a.ANNOUNCEMENT))),
        ("players", players, (batch.games, capacity)),
        ("results", out, (batch.games, capacity, len(RESULT))),
    ):
        if (
            value.shape != shape
            or value.dtype != torch.int32
            or value.device != device
            or not value.is_contiguous()
        ):
            raise ValueError("Invalid device live-grant " + name)
    batch.module.launch(
        "rules_query_announcements",
        batch._native_arguments(0)
        + [
            requests,
            players,
            out,  # Staged flags are unused by the distinct emission route.
            out,
            out,
            0,
            out,
            0,
            out,
            0,
            0,
            6,  # AQ_LIVE_GRANTED_ACTIVATIONS; participant mode5 stays reserved.
            out,
            0,
            0,
            capacity,
            capacity,
        ],
        batch.games * capacity,
    )
    return out
