"""Announcement rows: one request to play a land, cast or activate."""

from mtgai.rules import schema as abi
from mtgai.rules.layout import MANA_COLORS


def normalize_announcement(row):
    result = list(row)
    if len(result) != len(abi.ANNOUNCEMENT) or any(type(w) is not int for w in result):
        raise ValueError("An announcement has ANNOUNCEMENT integer fields")
    return result


def announcement(kind, slot, incarnation, *, ability=0, spend=(), **fields):
    """An announcement row from named fields; ``spend`` is six mana amounts."""
    values = dict(kind=kind, slot=slot, incarnation=incarnation, ability=ability)
    values["mana_choice"] = -1
    if spend:
        if len(spend) != len(MANA_COLORS):
            raise ValueError("Mana spending needs six color amounts")
        values.update(zip(MANA_COLORS, spend))
    unknown = set(fields) - set(abi.ANNOUNCEMENT)
    if unknown:
        raise ValueError(f"Unknown announcement fields {sorted(unknown)}")
    values.update(fields)
    return [values.get(name, 0) for name in abi.ANNOUNCEMENT]
