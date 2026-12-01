"""The card set as the learner sees it: vocabulary, printed facts and text.

Everything here is derived from ``cards/<set>.json``. The model reads each
card as an identity embedding plus three printed inputs: a 24-number fact
row (costs, types, power/toughness, colors), a 23-number exact cost row and
hashed words of its cost and rules text. The text is written in the older
Arena form (``o2oU`` for ``{2}{U}``) so that trained weights keep reading the
same words; :func:`model_text` does that conversion.
"""

from dataclasses import dataclass
from functools import cache
from itertools import combinations
import re

from mtgai.cards import COLORS, load_set

# A vocabulary entry for Ajani Resolute's emblem, kept so that trained
# embedding tables keep their shape. The engine never shows it as a card.
EMBLEM = 20000216
EMBLEM_TEXT = "Creatures you control get +2/+2."
SPELL_TYPES = (
    "Creature",
    "Artifact",
    "Enchantment",
    "Instant",
    "Sorcery",
    "Planeswalker",
    "Battle",
)
FACT_TYPES = (
    "Land",
    "Creature",
    "Planeswalker",
    "Artifact",
    "Enchantment",
    "Instant",
    "Sorcery",
    "Legendary",
)
COST_SYMBOLS = (
    tuple("WUBRGCX")
    + tuple("/".join(pair) for pair in combinations(COLORS, 2))
    + tuple("2/" + color for color in COLORS)
)
COST_FIELDS = ("has_printed_cost", "generic_amount") + COST_SYMBOLS
SYMBOL_RUN = re.compile(r"(?:\{[^{}]+\})+")
SYMBOL = re.compile(r"\{([^{}]+)\}")


def legacy_symbols(run):
    """``{2}{W/U}`` -> ``o2o(W/U)``: the older notation the model was trained on."""
    return "".join(
        "o(" + symbol + ")" if "/" in symbol else "o" + symbol
        for symbol in SYMBOL.findall(run)
    )


def legacy_text(text):
    """Rules text with each run of mana symbols in older notation, in braces."""
    return SYMBOL_RUN.sub(lambda match: "{" + legacy_symbols(match.group()) + "}", text)


@dataclass(frozen=True)
class Entry:
    printing: int
    name: str
    role: str
    types: str
    mana_cost: str
    power: str | None
    toughness: str | None
    loyalty: int | None
    colors: str
    rules: tuple[str, ...]

    @property
    def is_land(self):
        return "Land" in self.types

    @property
    def is_spell(self):
        return any(kind in self.types for kind in SPELL_TYPES)


class Catalog:
    """Learner vocabulary for one card set."""

    def __init__(self, code="FRA"):
        cards = load_set(code)
        self.code = code
        self.entries = {
            card.arena_id: Entry(
                card.arena_id,
                card.name,
                card.role,
                card.types,
                card.mana_cost,
                card.power,
                card.toughness,
                card.loyalty,
                card.colors,
                tuple(rule.text for rule in card.rules),
            )
            for card in cards.cards.values()
        }
        self.entries[EMBLEM] = Entry(
            EMBLEM,
            "Ajani Emblem",
            "emblem",
            "Emblem",
            "",
            None,
            None,
            None,
            "",
            (EMBLEM_TEXT,),
        )
        self.printings = sorted(self.entries)
        self.basic_ids = {
            color: next(
                entry.printing
                for entry in self.entries.values()
                if entry.role == "basic" and entry.name == name
            )
            for color, name in zip(
                COLORS, ("Plains", "Island", "Swamp", "Mountain", "Forest")
            )
        }

    def model_text(self, printing):
        entry = self.entries[printing]
        return (
            legacy_symbols(entry.mana_cost)
            + " "
            + " ".join(legacy_text(rule) for rule in entry.rules)
        )

    def card_facts(self, printing):
        """Printed costs, types, power/toughness and colors; no strategic scores."""
        entry = self.entries[printing]
        facts = [0.0] * 24
        for symbol in SYMBOL.findall(entry.mana_cost):
            if symbol.isdigit():
                facts[0] += int(symbol)
            elif symbol in "WUBRGCX":
                facts[1 + "WUBRGCX".index(symbol)] += 1
            else:
                facts[8] += 1  # A hybrid symbol, never a chosen payment.
        for index, kind in enumerate(FACT_TYPES):
            facts[9 + index] = float(kind in entry.types)
        # The trained model reads a planeswalker's loyalty in the toughness slot.
        toughness = entry.loyalty if entry.loyalty is not None else entry.toughness
        for index, value in enumerate((entry.power, toughness)):
            try:
                facts[17 + index] = float(value or 0)
            except ValueError:
                pass
        # Token colors are left out: the trained model never saw them.
        for color in "" if entry.role == "token" else entry.colors:
            facts[19 + COLORS.index(color)] = 1.0
        return facts

    def cost_facts(self, printing):
        """Counts of each printed mana symbol, with generic amounts summed."""
        facts = [0] * len(COST_FIELDS)
        symbols = SYMBOL.findall(self.entries[printing].mana_cost)
        if symbols:
            facts[0] = 1
        for symbol in symbols:
            if symbol.isdecimal():
                facts[1] += int(symbol)
            else:
                if "/" in symbol and symbol[0] != "2":
                    symbol = "/".join(sorted(symbol.split("/"), key=COLORS.index))
                facts[2 + COST_SYMBOLS.index(symbol)] += 1
        return facts


@cache
def catalog(code="FRA"):
    return Catalog(code)
