"""Read mana costs in standard notation (``{2}{W/U}{U}``) into rules data.

The engine checks a player's proposed payment on the GPU; this module only
encodes what a cost asks for. It accepts generic, colored, colorless and X
symbols, one group of hybrid symbols sharing the same two colors, and any
number of "two-or-colored" symbols (``{2/W}``).
"""

from dataclasses import dataclass
import re

COLORS = ("white", "blue", "black", "red", "green", "colorless")
# Mana color index, as used by mana abilities and the mana pool.
SYMBOLS = dict(zip("WUBRGC", range(6), strict=True))
SYMBOL = re.compile(r"\{(\d+|[WUBRGCX]|[WUBRGC]/[WUBRGC]|2/[WUBRG])\}")

# Two-or-colored symbols are counted per color in five six-bit fields.
TWO_BRID_BITS = 6
TWO_BRID_MAX = (1 << TWO_BRID_BITS) - 1


@dataclass(frozen=True)
class ManaCost:
    generic: int = 0
    colored: tuple[int, ...] = (0, 0, 0, 0, 0, 0)
    hybrid_mask: int = 0
    hybrid_count: int = 0
    x_symbols: int = 0
    two_brid: int = 0

    @property
    def mana_value(self):
        """CR 202.3, counting X as zero and each {2/C} as two."""
        return (
            self.generic
            + sum(self.colored)
            + self.hybrid_count
            + 2 * sum(two_brid_counts(self.two_brid))
        )

    def fields(self):
        return dict(
            generic=self.generic,
            **dict(zip(COLORS, self.colored, strict=True)),
            hybrid_mask=self.hybrid_mask,
            hybrid_count=self.hybrid_count,
            two_brid=self.two_brid,
        )


def parse(text):
    symbols = SYMBOL.findall(text)
    if "".join("{" + symbol + "}" for symbol in symbols) != text:
        raise ValueError(f"Unsupported mana cost: {text!r}")
    generic = hybrid_mask = hybrid_count = x_symbols = 0
    colored = [0] * len(COLORS)
    two_brid = [0] * 5
    for symbol in symbols:
        if symbol.isdigit():
            generic += int(symbol)
        elif symbol == "X":
            x_symbols += 1
        elif symbol in SYMBOLS:
            colored[SYMBOLS[symbol]] += 1
        else:
            first, second = symbol.split("/")
            if first == "2":
                two_brid[SYMBOLS[second]] += 1
                continue
            if first == second:
                raise ValueError("Hybrid alternatives must be distinct")
            mask = (1 << SYMBOLS[first]) | (1 << SYMBOLS[second])
            if hybrid_mask not in (0, mask):
                raise ValueError("Hybrid symbols of different color pairs")
            hybrid_mask = mask
            hybrid_count += 1
    if any(value >= 2**31 for value in (generic, hybrid_count, *colored)):
        raise ValueError("Mana cost fields must fit int32")
    cost = ManaCost(
        generic,
        tuple(colored),
        hybrid_mask,
        hybrid_count,
        x_symbols,
        pack_two_brid(two_brid),
    )
    if cost.mana_value >= 2**31:
        raise ValueError("Mana value must fit int32")
    return cost


def pack_two_brid(counts):
    counts = tuple(counts)
    if len(counts) != 5 or any(
        type(count) is not int or not 0 <= count <= TWO_BRID_MAX for count in counts
    ):
        raise ValueError("Two-or-colored counts need five values in 0..63")
    return sum(count << (TWO_BRID_BITS * color) for color, count in enumerate(counts))


def two_brid_counts(value):
    if type(value) is not int or not 0 <= value < (1 << (5 * TWO_BRID_BITS)):
        raise ValueError("Invalid packed two-or-colored counts")
    return tuple(
        (value >> (TWO_BRID_BITS * color)) & TWO_BRID_MAX for color in range(5)
    )
