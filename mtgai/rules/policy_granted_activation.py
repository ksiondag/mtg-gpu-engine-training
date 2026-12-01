"""Model operands (q6) for activated abilities that other cards grant.

Ranks are frozen across the full current granting catalog, independent of live
providers/recipients or menu order. Offset4 is the measured maximum printed
ordinal in the full current catalog; shape and roles are unchanged.
"""

PRINTED_ORDINAL_MAXIMUM = 4
GRANTED_IDENTITIES = (
    (106293, 208156),
    (106357, 208219),
    (106452, 208321),
    (106468, 208343),
    (106483, 208367),
    (106499, 208385),
    (106500, 208387),
    (106513, 208405),
    (106518, 208414),
    (106574, 128582),
)


def operand(printing, ability):
    """The model operand of a granted ability; never a legality lookup."""
    try:
        return (
            PRINTED_ORDINAL_MAXIMUM + GRANTED_IDENTITIES.index((printing, ability)) + 1
        )
    except ValueError:
        return 0


def cuda_source():
    lines = [
        "__device__ int policy_granted_activation_operand(int printing, int ability) {"
    ]
    for printing, ability in GRANTED_IDENTITIES:
        lines.extend(
            [
                f"    if (printing == {printing} && ability == {ability}) {{",
                f"        return {operand(printing, ability)};",
                "    }",
            ]
        )
    return "\n".join([*lines, "    return 0;", "}", ""])
