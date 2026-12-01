"""Play boosters from ``cards/<set>-booster.json``: Sealed pools and Draft packs.

Slot rates follow the published Arena drop rates. Two parts are approximations,
noted in the booster file: the echoed pair and single are drawn independently,
and the foil slot's rarity weights are aggregate figures, not measured odds.
"""

from collections import Counter
from functools import cache
import json
import random

from mtgai.cards import CARD_DIRECTORY, load_set

SLOT_SIZES = dict(
    common=71,
    uncommon=43,
    rare=50,
    mythic=20,
    echo_uncommon=66,
    echo_rare=14,
    echo_mythic=6,
    dual=10,
    basic=5,
    special_guest=10,
)


class Boosters:
    def __init__(self, code="FRA"):
        document = json.loads(
            (CARD_DIRECTORY / (code.lower() + "-booster.json")).read_text()
        )
        cards = load_set(code).cards
        self.sheets = document["sheets"]
        if {key: len(value) for key, value in self.sheets.items()} != SLOT_SIZES:
            raise ValueError("Unexpected booster sheet sizes")
        eligible = {i for i, card in cards.items() if card.role in ("draft", "basic")}
        every = [card for sheet in self.sheets.values() for card in sheet]
        if len(set(every)) != len(every) or set(every) != eligible:
            raise ValueError("Booster sheets must partition the set's cards")
        self.pairs = {rarity: [] for rarity in ("uncommon", "rare", "mythic")}
        for pair in document["echoed_pairs"]:
            rarity = cards[pair[0]].rarity
            if len(pair) != 2 or cards[pair[1]].rarity != rarity:
                raise ValueError("Echoed pair rarities differ")
            if not set(pair) <= set(self.sheets["echo_" + rarity]):
                raise ValueError("Echoed pair is outside its rarity sheet")
            self.pairs[rarity].append(list(pair))
        paired = Counter(
            card for pairs in self.pairs.values() for pair in pairs for card in pair
        )
        if paired != Counter(
            card for rarity in self.pairs for card in self.sheets["echo_" + rarity]
        ):
            raise ValueError("Echoed pairs must cover every echoed card once")

    @staticmethod
    def echo_rarity(rng):
        # Sequential upgrades: uncommon -> rare at 1 in 10, then rare -> mythic at 1 in 5.7.
        if rng.random() >= 0.1:
            return "uncommon"
        return "mythic" if rng.random() < 1 / 5.7 else "rare"

    def slots(self, rng):
        """One booster as named slots."""
        sheets = self.sheets
        guest = rng.randrange(55) == 0
        common = rng.sample(sheets["common"], 5 if guest else 6)
        uncommon = rng.choice(sheets["uncommon"])
        wildcard_sheet = sheets["common"] if rng.random() < 0.23 else sheets["uncommon"]
        wildcard = rng.choice(
            [card for card in wildcard_sheet if card not in common + [uncommon]]
        )
        pair = list(rng.choice(self.pairs[self.echo_rarity(rng)]))
        single = rng.choice(
            [
                card
                for card in sheets["echo_" + self.echo_rarity(rng)]
                if card not in pair
            ]
        )
        main_rarity = "mythic" if rng.random() < 0.167 else "rare"
        foil_rarity = rng.choices(
            ("common", "uncommon", "rare", "mythic"), weights=(496, 411, 72, 21)
        )[0]
        foil_sheet = sheets[foil_rarity] + sheets.get("echo_" + foil_rarity, [])
        return {
            "common": common,
            "special_guest": [rng.choice(sheets["special_guest"])] if guest else [],
            "uncommon": [uncommon],
            "wildcard": [wildcard],
            "echoed_pair": pair,
            "echoed_single": [single],
            "rare_mythic": [rng.choice(sheets[main_rarity])],
            "foil": [rng.choice(foil_sheet)],
            "land": [
                rng.choice(sheets["dual"] if rng.random() < 0.545 else sheets["basic"])
            ],
        }

    def pack(self, rng):
        cards = [card for slot in self.slots(rng).values() for card in slot]
        rng.shuffle(cards)
        return cards

    def sealed_pool(self, seed):
        """Six boosters; returns the pool and its slots."""
        rng = random.Random(seed)
        slots = [self.slots(rng) for _ in range(6)]
        return [
            card for pack in slots for slot in pack.values() for card in slot
        ], slots

    def draft_packs(self, seed, seats=8):
        """``[round][seat][card]`` for a three-round draft."""
        rng = random.Random(seed)
        return [[self.pack(rng) for _ in range(seats)] for _ in range(3)]


@cache
def boosters(code="FRA"):
    return Boosters(code)
