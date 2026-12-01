"""Named transport for a bounded multiset of represented counter kinds."""

from mtgai.rules.schema import COUNTERS

# Stable transport indexing only. Native validate_counter_removal certifies every
# candidate; this list supplies no card legality or current-state assumptions.
REMOVAL_CODES = tuple(
    code
    for code in range(1 << (2 * len(COUNTERS)))
    if sum((code >> (2 * index)) & 3 for index in range(len(COUNTERS))) <= 3
)


def cuda_removal_codes():
    return (
        "#define COUNTER_REMOVAL_CANDIDATES "
        + str(len(REMOVAL_CODES))
        + "\n"
        + "__device__ __constant__ int counter_removal_codes[COUNTER_REMOVAL_CANDIDATES] = {"
        + ", ".join(str(code) for code in REMOVAL_CODES)
        + "};\n"
    )
