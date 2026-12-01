"""Retained ACTIVATE q[6] compatibility, separate from native ability identities.

The model's ordinals order mana and nonmana profiles together. Native
catalog order differs on seven printings. Only these nine nonmana identities
need overrides. This changes no gameplay tables.
"""

ACTIVATE_ORDINAL_OVERRIDES = {
    (106272, 153236): 1,  # Undulating Witness, battlefield ability
    (106272, 170331): 2,  # Undulating Witness, hand ability
    (106419, 208291): 2,  # Murmuring Volume
    (106424, 208293): 2,  # Hall of Echoes
    (106426, 208294): 2,  # Hexhaven Dueling Arena, first nonmana ability
    (106426, 208295): 3,  # Hexhaven Dueling Arena, second nonmana ability
    (106433, 208297): 2,  # Room of Refuge
    (106436, 208299): 2,  # Theorist's Sanctum
    (106443, 208308): 2,  # Gideon's Memorial
}

# Native Emrakul-granted mana has no printed ACTIVATE profile. None is
# metadata, and zero is its model-field sentinel if queried; FLOAT/PAY keep their
# independent color/unit operands and never use this helper.
NATIVE_ONLY_ORDINALS = {(106225, 1471): None}


def cuda_source():
    """Emit the same small keyed mapping without per-game storage or row indices."""
    lines = [
        "__device__ int policy_retained_activation_ordinal(int printing, int ability, int native_ordinal) {",
    ]
    for printing, ability in NATIVE_ONLY_ORDINALS:
        lines.extend(
            [
                f"    if (printing == {printing} && ability == {ability}) {{",
                "        return 0;",
                "    }",
            ]
        )
    for (printing, ability), ordinal in ACTIVATE_ORDINAL_OVERRIDES.items():
        lines.extend(
            [
                f"    if (printing == {printing} && ability == {ability}) {{",
                f"        return {ordinal};",
                "    }",
            ]
        )
    return "\n".join([*lines, "    return native_ordinal;", "}", ""])
