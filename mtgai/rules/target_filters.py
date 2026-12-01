"""Build and check target-filter values.

A target filter is a base ID from ``schema.TARGET_FILTER`` combined with
``schema.TARGET_FLAG`` qualifiers. Base IDs below 32 accept qualifiers (an
optional target, a color, legendary or not, and a numeric bound on power,
toughness or mana value). Larger IDs were added once those bits were taken;
they stand alone, apart from a few that may be optional.
"""

from mtgai.rules.schema import TARGET_FILTER, TARGET_FLAG, TARGET_PROFILE_ENCODING

# Larger IDs that accept no qualifiers.
EXACT = frozenset(
    TARGET_FILTER[name]
    for name in (
        "OWN_GRAVEYARD_INSTANT_OR_SORCERY_CARD",
        "NONCREATURE_SPELL",
        "NONCREATURE_NONLAND_PERMANENT",
        "SPELL_OR_CREATURE",
        "ARTIFACT_OR_CREATURE",
        "OPPONENT_PERMANENT",
        "CREATURE_ATTACKED_THIS_TURN",
        "ATTACKING_OR_BLOCKING_CREATURE",
        "CONTROLLED_CREATURE_OR_PLANESWALKER",
        "ACTIVATED_OR_TRIGGERED_ABILITY",
    )
)
# Larger IDs that may only be made optional.
OPTIONAL_ONLY = frozenset(
    TARGET_FILTER[name]
    for name in ("LAND", "OPPONENT_ARTIFACT_OR_CREATURE", "ANY_GRAVEYARD_CARD")
)
# Bases that can be bounded by current power or toughness, or be legendary.
CREATURES = frozenset(
    TARGET_FILTER[name]
    for name in (
        "OTHER_FRIENDLY_CREATURE",
        "OTHER_CONTROLLED_CREATURE",
        "CREATURE",
        "FRIENDLY_CREATURE",
        "CREATURE_WITH_PLUS_COUNTER",
        "CREATURE_WITH_FLYING",
        "OPPONENT_CREATURE",
    )
)
QUALIFIERS = (
    TARGET_FLAG["NONLEGENDARY"]
    | TARGET_FLAG["LEGENDARY"]
    | TARGET_FLAG["OPTIONAL"]
    | TARGET_FLAG["COLOR_MASK"]
    | TARGET_FLAG["BOUND_MAXIMUM"]
    | TARGET_FLAG["BOUND_POWER"]
    | TARGET_FLAG["BOUND_TOUGHNESS"]
    | TARGET_FLAG["BOUND_MASK"]
)
BOUNDS = (
    TARGET_FLAG["BOUND_MASK"]
    | TARGET_FLAG["BOUND_MAXIMUM"]
    | TARGET_FLAG["BOUND_POWER"]
    | TARGET_FLAG["BOUND_TOUGHNESS"]
)


def base(profile):
    """The base ID of a target filter, without its qualifiers."""
    if profile in EXACT:
        return profile
    unqualified = profile & ~TARGET_FLAG["OPTIONAL"]
    if unqualified in OPTIONAL_ONLY - {TARGET_FILTER["ANY_GRAVEYARD_CARD"]}:
        return unqualified
    if (
        profile & TARGET_PROFILE_ENCODING["LEGACY_BASE_MASK"] == 0
        and profile & TARGET_PROFILE_ENCODING["EXTENSION_TAG"]
    ):
        return profile & TARGET_PROFILE_ENCODING["EXTENSION_MASK"]
    return profile & ~QUALIFIERS


def is_valid(profile):
    if type(profile) is not int or not 0 <= profile < 2**31:
        return False
    found = base(profile)
    if found not in TARGET_FILTER.values():
        return False
    if found in EXACT:
        return profile == found
    if found in OPTIONAL_ONLY:
        return profile in (found, found | TARGET_FLAG["OPTIONAL"])
    if found == TARGET_FILTER["NONE"]:
        return profile == 0
    if found == TARGET_FILTER["OWN_GRAVEYARD_CREATURE_CARD"]:
        return not profile & (
            TARGET_FLAG["COLOR_MASK"]
            | TARGET_FLAG["BOUND_POWER"]
            | TARGET_FLAG["BOUND_TOUGHNESS"]
        )
    if profile & TARGET_FLAG["LEGENDARY"] and found not in (
        CREATURES | {TARGET_FILTER["OWN_GRAVEYARD_CARD"]}
    ):
        return False
    power = bool(profile & TARGET_FLAG["BOUND_POWER"])
    toughness = bool(profile & TARGET_FLAG["BOUND_TOUGHNESS"])
    if power and toughness:
        return False
    if power or toughness:
        return found in CREATURES
    return True


def with_bound(profile, value, *, maximum=False, toughness=False, power=False):
    """Add a numeric bound: mana value by default, or current power/toughness."""
    if power and toughness:
        raise ValueError("A numeric bound applies to one characteristic")
    lower = 0 if maximum or toughness or power else 1
    if type(value) is not int or not lower <= value < 2**15:
        raise ValueError(f"Target bound must be between {lower} and 32767")
    if not is_valid(profile) or base(profile) == TARGET_FILTER["NONE"]:
        raise ValueError("Unknown target filter")
    if base(profile) in EXACT | OPTIONAL_ONLY:
        raise ValueError("This target filter takes no numeric bound")
    if profile & BOUNDS:
        raise ValueError("Target filter already has a numeric bound")
    if (power or toughness) and base(profile) not in CREATURES:
        raise ValueError("Power and toughness bounds need a creature target filter")
    return (
        profile
        | (TARGET_FLAG["BOUND_MAXIMUM"] if maximum else 0)
        | (TARGET_FLAG["BOUND_POWER"] if power else 0)
        | (TARGET_FLAG["BOUND_TOUGHNESS"] if toughness else 0)
        | (value << TARGET_FLAG["BOUND_SHIFT"])
    )


def with_minimum_toughness(profile, minimum):
    return with_bound(profile, minimum, toughness=True)


def with_maximum_power(profile, maximum):
    return with_bound(profile, maximum, maximum=True, power=True)


def with_legendary(profile):
    if not is_valid(profile) or base(profile) not in (
        CREATURES | {TARGET_FILTER["OWN_GRAVEYARD_CARD"]}
    ):
        raise ValueError("Legendary needs a creature or own-graveyard-card filter")
    return profile | TARGET_FLAG["LEGENDARY"]


def with_minimum_mana_value(profile, minimum):
    return with_bound(profile, minimum)


def with_maximum_mana_value(profile, maximum):
    return with_bound(profile, maximum, maximum=True)


# Bases that accept a color requirement.
COLORED = frozenset(
    TARGET_FILTER[name]
    for name in (
        "OTHER_FRIENDLY_CREATURE",
        "CREATURE",
        "OTHER_NONLAND_PERMANENT",
        "FRIENDLY_CREATURE",
        "OPPONENT_CREATURE_OR_PLANESWALKER",
        "CREATURE_OR_PLANESWALKER",
        "CREATURE_WITH_PLUS_COUNTER",
        "CREATURE_WITH_FLYING",
        "OPPONENT_CREATURE",
    )
)


def with_required_colors(profile, colors):
    """Require any of these WUBRG colors on a battlefield target."""
    if type(profile) is not int or type(colors) is not int or not 0 < colors <= 31:
        raise ValueError("A target color clause needs a WUBRG mask")
    if profile & TARGET_FLAG["COLOR_MASK"]:
        raise ValueError("Target filter already has a color clause")
    if base(profile) not in COLORED:
        raise ValueError("This target filter takes no color clause")
    return profile | (colors << TARGET_FLAG["COLOR_SHIFT"])
