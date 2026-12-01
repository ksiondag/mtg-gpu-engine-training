"""Card definitions for one set, read from ``cards/<set>.json``.

Each card is a plain record: name, Arena card ID, cost, types, power and
toughness or loyalty, colors, rarity and rules text with Arena ability IDs.
Costs and rules text use standard mana notation (``{2}{U}``, ``{T}``). This
module only reads and checks the data; turning rules text into game behaviour
is the engine's job.
"""

from collections import Counter
from dataclasses import dataclass
from functools import cache
import json
from pathlib import Path
import re

CARD_DIRECTORY = Path(__file__).resolve().parents[1] / "cards"
COLORS = "WUBRG"
ROLES = ("draft", "basic", "face", "token")
RARITIES = ("common", "uncommon", "rare", "mythic", "basic")
SYMBOL = re.compile(r"\{([^{}]+)\}")
COST_SYMBOL = re.compile(r"\d+|[WUBRGCX]|[WUBRG]/[WUBRG]|2/[WUBRG]")
RULES_SYMBOL = re.compile(r"\d+|[WUBRGCXTQ]|[WUBRG]/[WUBRG]|2/[WUBRG]")


@dataclass(frozen=True)
class Rule:
    text: str
    ability_id: int | None = None
    loyalty_cost: int | str | None = None  # "-X" for a variable cost.
    modal_children: tuple[int, ...] = ()
    modal_choose: tuple[int, int] | None = None  # Fewest and most modes chosen.


@dataclass(frozen=True)
class Card:
    arena_id: int
    name: str
    role: str
    types: str
    rarity: str | None = None
    mana_cost: str = ""
    subtypes: str = ""
    power: str | None = None
    toughness: str | None = None
    loyalty: int | None = None
    colors: str = ""
    rules: tuple[Rule, ...] = ()
    prepared_face: int | None = None
    created_by: tuple[tuple[int, int], ...] = ()
    counters: tuple[tuple[str, int], ...] = ()
    note: str | None = None

    @property
    def cost_symbols(self):
        """``'{2}{W/U}'`` -> ``('2', 'W/U')``."""
        return tuple(SYMBOL.findall(self.mana_cost))

    @property
    def mana_value(self):
        total = 0
        for symbol in self.cost_symbols:
            if symbol.isdigit():
                total += int(symbol)
            elif symbol.startswith("2/"):
                total += 2
            elif symbol != "X":
                total += 1
        return total


@dataclass(frozen=True)
class CardSet:
    code: str
    name: str
    cards: dict
    alternate_printings: dict

    def card(self, arena_id):
        """A card by Arena ID, following cosmetic printings to their canonical card."""
        return self.cards[self.alternate_printings.get(arena_id, arena_id)]

    def with_role(self, role):
        return [card for card in self.cards.values() if card.role == role]


@dataclass(frozen=True)
class Booster:
    code: str
    sheets: dict
    echoed_pairs: tuple[tuple[int, int], ...]


def check_symbols(text, pattern, where):
    for symbol in SYMBOL.findall(text):
        if not pattern.fullmatch(symbol):
            raise ValueError(f"{where}: unknown mana symbol {{{symbol}}}")


def parse_card(row):
    where = f"card {row.get('arena_id')} {row.get('name')!r}"
    allowed = set(Card.__dataclass_fields__)
    unknown = set(row) - allowed
    if unknown:
        raise ValueError(f"{where}: unknown fields {sorted(unknown)}")
    if row["role"] not in ROLES:
        raise ValueError(f"{where}: unknown role {row['role']!r}")
    if row.get("rarity") is not None and row["rarity"] not in RARITIES:
        raise ValueError(f"{where}: unknown rarity {row['rarity']!r}")
    if set(row.get("colors", "")) - set(COLORS):
        raise ValueError(f"{where}: unknown colors {row['colors']!r}")
    cost = row.get("mana_cost", "")
    if cost and SYMBOL.sub("", cost):
        raise ValueError(f"{where}: cost is not a sequence of symbols: {cost!r}")
    check_symbols(cost, COST_SYMBOL, where)
    rules = []
    for rule in row.get("rules", []):
        check_symbols(rule["text"], RULES_SYMBOL, where)
        rules.append(
            Rule(
                text=rule["text"],
                ability_id=rule.get("ability_id"),
                loyalty_cost=rule.get("loyalty_cost"),
                modal_children=tuple(rule.get("modal_children", ())),
                modal_choose=(
                    tuple(rule["modal_choose"]) if "modal_choose" in rule else None
                ),
            )
        )
    created_by = tuple(
        (c["arena_id"], c["ability_id"]) for c in row.get("created_by", ())
    )
    counters = tuple(sorted(row.get("counters", {}).items()))
    fields = {
        k: v for k, v in row.items() if k not in ("rules", "created_by", "counters")
    }
    return Card(**fields, rules=tuple(rules), created_by=created_by, counters=counters)


def check_set(cards, alternate_printings):
    for card in cards.values():
        where = f"card {card.arena_id} {card.name!r}"
        if card.role in ("draft", "basic") and card.rarity is None:
            raise ValueError(f"{where}: draftable cards need a rarity")
        if ("Planeswalker" in card.types) != (card.loyalty is not None):
            raise ValueError(f"{where}: loyalty belongs to planeswalkers only")
        if (
            card.prepared_face is not None
            and cards.get(card.prepared_face, None) is None
        ):
            raise ValueError(f"{where}: prepared face {card.prepared_face} is missing")
        for creator, ability in card.created_by:
            source = cards.get(creator)
            if source is None or ability not in {r.ability_id for r in source.rules}:
                raise ValueError(
                    f"{where}: created by unknown ability {creator}/{ability}"
                )
    faces = [c.prepared_face for c in cards.values() if c.prepared_face is not None]
    if sorted(faces) != sorted(c.arena_id for c in cards.values() if c.role == "face"):
        raise ValueError("every face must belong to exactly one prepared card")
    for printing, canonical in alternate_printings.items():
        if printing in cards or canonical not in cards:
            raise ValueError(f"alternate printing {printing} -> {canonical} is invalid")


@cache
def load_set(code):
    data = json.loads((CARD_DIRECTORY / f"{code.lower()}.json").read_text())
    if data["set"] != code:
        raise ValueError(f"{code}: file declares set {data['set']!r}")
    cards = {}
    for row in data["cards"]:
        card = parse_card(row)
        if card.arena_id in cards:
            raise ValueError(f"{code}: duplicate Arena ID {card.arena_id}")
        cards[card.arena_id] = card
    alternate = {}
    for printing, canonical in data["alternate_printings"]["pairs"]:
        if printing in alternate:
            raise ValueError(f"{code}: duplicate alternate printing {printing}")
        alternate[printing] = canonical
    check_set(cards, alternate)
    return CardSet(code, data["name"], cards, alternate)


@cache
def load_booster(code):
    data = json.loads((CARD_DIRECTORY / f"{code.lower()}-booster.json").read_text())
    if data["set"] != code:
        raise ValueError(f"{code}: booster file declares set {data['set']!r}")
    cards = load_set(code).cards
    sheets = {name: tuple(ids) for name, ids in data["sheets"].items()}
    listed = [arena_id for ids in sheets.values() for arena_id in ids]
    draftable = {c.arena_id for c in cards.values() if c.role in ("draft", "basic")}
    if len(listed) != len(set(listed)) or set(listed) != draftable:
        raise ValueError(f"{code}: booster sheets must list every draftable card once")
    pairs = tuple(tuple(pair) for pair in data["echoed_pairs"])
    paired = Counter(arena_id for pair in pairs for arena_id in pair)
    echoed = Counter(
        arena_id
        for name, ids in sheets.items()
        if name.startswith("echo_")
        for arena_id in ids
    )
    if any(len(pair) != 2 for pair in pairs) or paired != echoed:
        raise ValueError(f"{code}: echoed pairs must cover every echoed card once")
    return Booster(code, sheets, pairs)
