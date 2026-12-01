"""Creature and planeswalker types as bit sets.

The type lists come from the Comprehensive Rules (205.3m and 205.3j) and are
stored in ``cards/subtypes.json``. A type's position in its list is its
identity, so new types are appended. Bit sets are split into 31-bit words to
stay positive in int32 state.
"""

from functools import cache
import json
import re

from mtgai.cards import CARD_DIRECTORY
from mtgai.rules import schema


@cache
def _vocabulary():
    return json.loads((CARD_DIRECTORY / "subtypes.json").read_text())


@cache
def creature_type_names():
    names = tuple(row["name"] for row in _vocabulary()["creature"]["types"])
    if len(names) != schema.CREATURE_TYPE_ID["COUNT"] or len(set(names)) != len(names):
        raise ValueError("The creature type list does not match the state layout")
    return names


@cache
def planeswalker_type_names():
    names = tuple(_vocabulary()["planeswalker"]["types"])
    if len(names) != schema.PLANESWALKER_TYPE_ID["COUNT"] or len(set(names)) != len(
        names
    ):
        raise ValueError("The planeswalker type list does not match the state layout")
    return names


def creature_type_model_operands():
    """The value the model receives for each creature type, in list order."""
    return tuple(
        row["arena_subtype_id"] if row["arena_subtype_id"] is not None else -index - 1
        for index, row in enumerate(_vocabulary()["creature"]["types"])
    )


def _encode(indices, words, bits):
    encoded = [0] * words
    for index in indices:
        encoded[index // bits] |= 1 << (index % bits)
    return encoded


def creature_type_id(name):
    """The identity stored for a chosen creature type."""
    try:
        index = creature_type_names().index(name)
    except ValueError:
        raise ValueError(f"Not a creature type: {name!r}") from None
    return schema.CREATURE_TYPE_ID["FIRST"] + index


def encode_creature_types(names):
    first = schema.CREATURE_TYPE_ID["FIRST"]
    return _encode(
        (creature_type_id(name) - first for name in names),
        schema.CREATURE_TYPE_ID["WORDS"],
        schema.CREATURE_TYPE_ID["BITS"],
    )


def encode_planeswalker_types(names):
    known = planeswalker_type_names()
    indices = []
    for name in names:
        if name not in known:
            raise ValueError(f"Not a planeswalker type: {name!r}")
        indices.append(known.index(name))
    return _encode(
        indices,
        schema.PLANESWALKER_TYPE_ID["WORDS"],
        schema.PLANESWALKER_TYPE_ID["BITS"],
    )


@cache
def printed_creature_types(text):
    """Creature types named in a type line or rules text, as words."""
    return encode_creature_types(
        name
        for name in creature_type_names()
        if re.search(r"(?<![\w-])" + re.escape(name) + r"(?![\w-])", text)
    )


def printed_planeswalker_types(text):
    known = set(planeswalker_type_names())
    return encode_planeswalker_types(name for name in text.split() if name in known)
