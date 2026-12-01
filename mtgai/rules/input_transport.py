"""Reclaim consumed external inputs without altering rules continuations."""

from mtgai.rules import schema as abi

TRANSPORT = (
    ("commands", "command", "command_count", "command_counts"),
    ("look_observations", "look_observation_index", "look_observation_count", None),
    ("draw_observations", "draw_index", "draw_count", "draw_counts"),
    (
        "action_observations",
        "action_observation_index",
        "action_observation_count",
        "action_observation_counts",
    ),
)


def compact(batch, game):
    """Keep unread FIFO rows and reset only their transport-relative cursors.

    Reading the device header synchronizes prior native consumption. No gameplay
    objects, frames, choices, trace entries or rules continuation fields change.
    Counts must agree with the host producer before any buffer is rewritten.
    """
    if type(game) is not int or not 0 <= game < batch.games:
        raise ValueError("Unknown game")
    header = batch.headers[game].cpu().tolist()
    plans = []
    for name, cursor_name, count_name, producer in TRANSPORT:
        buffer = getattr(batch, name)
        cursor, count = (header[abi.H[k]] for k in (cursor_name, count_name))
        if not 0 <= cursor <= count <= buffer.shape[1]:
            raise ValueError("Invalid consumed input range")
        if producer is not None and getattr(batch, producer)[game] != count:
            raise ValueError("Input producer/device count differs")
        plans.append((name, cursor_name, count_name, producer, cursor, count))
    reclaimed = {}
    for name, cursor_name, count_name, producer, cursor, count in plans:
        reclaimed[name] = cursor
        if not cursor:
            continue
        buffer = getattr(batch, name)
        remaining = count - cursor
        if remaining:
            buffer[game, :remaining].copy_(buffer[game, cursor:count].clone())
        buffer[game, remaining:count].zero_()
        batch.headers[game, abi.H[cursor_name]] = 0
        batch.headers[game, abi.H[count_name]] = remaining
        if producer is not None:
            getattr(batch, producer)[game] = remaining
    return reclaimed
