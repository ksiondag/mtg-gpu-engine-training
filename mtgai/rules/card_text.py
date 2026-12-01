"""Turn a card's printed fields (type line, colors, name) into engine values."""

from functools import cache

from mtgai.cards import COLORS, load_set
from mtgai.rules.schema import CARD_TYPE, SUBTYPE

SUPERTYPES = ("Basic", "Legendary", "Token", "Snow", "World")


def type_mask(types):
    """``"Legendary Artifact Creature"`` -> the CARD_TYPE bits."""
    value = 0
    for word in types.split():
        if word in SUPERTYPES:
            continue
        name = "KINDRED" if word == "Tribal" else word.upper()
        if name not in CARD_TYPE:
            raise ValueError(f"Unknown card type: {word}")
        value |= CARD_TYPE[name]
    if not value:
        raise ValueError(f"No card type in {types!r}")
    return value


def subtype_mask(subtypes):
    """The subtypes the engine checks by name (SUBTYPE)."""
    words = subtypes.split()
    return sum(mask for name, mask in SUBTYPE.items() if name.title() in words)


def color_mask(card):
    """WUBRG bits; the card data lists every card's colors."""
    return sum(1 << COLORS.index(color) for color in card.colors)


@cache
def _name_keys(set_code):
    names = sorted({card.name for card in load_set(set_code).cards.values()})
    return {name: index for index, name in enumerate(names, 1)}


def name_key(name, set_code="FRA"):
    """A positive number per English card name in the set; 0 if unknown.

    Rules that care about a card's name (for example "cards named ...") compare
    these keys.
    """
    return _name_keys(set_code).get(name, 0)


def self_references(name):
    """Ways rules text refers to its own card: "this creature" or the name.

    Printed text uses the name up to a comma ("Ruric Thar" for "Ruric Thar,
    Magecrusher") or its first word ("Kiora" for "Kiora of Fire and Ashes").
    """
    names = {name, name.split(",")[0], name.split()[0]}
    return ("this creature", *sorted(names, key=len, reverse=True))


def matches_with_self_reference(printed, expected, name):
    """``expected`` written with "this creature"; ``printed`` may use the name."""
    for reference in self_references(name):
        for form in (reference, reference[:1].upper() + reference[1:]):
            candidate = expected.replace("this creature", form).replace(
                "This creature", form[:1].upper() + form[1:]
            )
            if printed == candidate:
                return True
    return False


def generic_self_reference(text, name):
    """Rules text with the card's own name written as "this creature".

    The checks in card_catalog compare against generic wording. A printed
    "Ruric Thar has hexproof..." reads as "This creature has hexproof...".
    """
    for reference in self_references(name)[1:]:
        if text.startswith(reference + " "):
            text = "This creature" + text[len(reference) :]
        text = text.replace(" " + reference + " ", " this creature ")
    return text
