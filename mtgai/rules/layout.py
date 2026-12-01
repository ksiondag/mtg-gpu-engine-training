"""Builders for the state-layout tables in ``schema``.

A *layout* maps field names to word offsets within one row of game state. A
*code table* maps names to the integer codes stored in a field. Both are plain
dicts, so Python and the generated CUDA ``#define``s read the same numbers.

The CUDA code indexes some runs of fields arithmetically (for example
``H_LIFE0 + player`` or ``ANN_WHITE + color``). The helpers below generate
those runs, so their adjacency is part of the declaration rather than an
accident of ordering.
"""

PLAYERS = 2
MANA_COLORS = ("white", "blue", "black", "red", "green", "colorless")


def fields(*parts):
    """Number names and runs of names consecutively from zero."""
    names = []
    for part in parts:
        names.extend([part] if isinstance(part, str) else part)
    duplicates = sorted({name for name in names if names.count(name) > 1})
    if duplicates:
        raise ValueError(f"Duplicate field names: {duplicates}")
    return {name: index for index, name in enumerate(names)}


def per_player(name, *suffixes):
    """``name0``, ``name1``; with suffixes, ``name0_a``, ``name0_b``, ``name1_a``..."""
    if not suffixes:
        return [f"{name}{player}" for player in range(PLAYERS)]
    return [
        f"{name}{player}_{suffix}" for player in range(PLAYERS) for suffix in suffixes
    ]


def mana(prefix=""):
    """The six mana words in WUBRG-then-colorless order, indexed by mana color."""
    return [prefix + color for color in MANA_COLORS]


def words(name, count):
    """``name_0`` .. ``name_{count-1}``, for bit sets wider than one word."""
    return [f"{name}_{index}" for index in range(count)]


def rows(name, count, columns):
    """``count`` consecutive rows of ``columns``: ``name_0_a``, ``name_0_b``, ``name_1_a``..."""
    return [f"{name}_{index}_{column}" for index in range(count) for column in columns]


def prefixed(prefixes, columns):
    """Rows named by prefix: ``a_x``, ``a_y``, ``b_x``, ``b_y``..."""
    return [prefix + column for prefix in prefixes for column in columns]


def codes(*names, start=0):
    """Consecutive codes; ``start=1`` keeps zero free to mean "none"."""
    return {name: start + index for index, name in enumerate(fields(*names))}


def flags(*names):
    """Single-bit codes that can be combined into a mask."""
    return {name: 1 << index for index, name in enumerate(fields(*names))}
