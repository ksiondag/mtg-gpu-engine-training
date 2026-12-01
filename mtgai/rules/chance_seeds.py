"""Public seed identity to the existing native uint32 chance stream.

This mapping is not a new RNG. Collisions are unavoidable in a 32-bit stream;
full nonnegative signed-int64 identities remain the journal/incident metadata.
"""

SEED_SCHEMA = "identity-u32-splitmix64-fold-v1"
MASK64 = (1 << 64) - 1


def validate_seed(seed):
    if type(seed) is not int or not 0 <= seed < 2**63:
        raise ValueError("A nonnegative signed-int64 integer seed ID is required")
    return seed


def validate_seeds(seeds):
    return [validate_seed(seed) for seed in seeds]


def native_seed(seed):
    """Identity below2**32, otherwise SplitMix64 finalizer then XOR its halves.

    Arithmetic wraps modulo2**64. The high-ID branch includes the conventional
    SplitMix64 Weyl increment before its two multiply/xorshift rounds. All input
    bits participate, but distinct public identities need not yield distinct RNGs.
    """
    validate_seed(seed)
    if seed < 2**32:
        return seed
    word = (seed + 0x9E3779B97F4A7C15) & MASK64
    word = ((word ^ (word >> 30)) * 0xBF58476D1CE4E5B9) & MASK64
    word = ((word ^ (word >> 27)) * 0x94D049BB133111EB) & MASK64
    word ^= word >> 31
    return (word ^ (word >> 32)) & 0xFFFFFFFF
