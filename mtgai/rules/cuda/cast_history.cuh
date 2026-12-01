// Turn-wide history is independent of which trigger listeners currently exist.
// Unknown imported counts stay unknown until a real turn boundary resets them.
__device__ bool can_record_noncreature_cast(int *header, int player) {
    int count = header[H_NONCREATURE_CASTS0 + player];
    if (count < -1 || count == 2147483647) {
        fail(header, count < -1 ? ERR_UNKNOWN : ERR_CAPACITY);
        return false;
    }
    return true;
}

__device__ int record_cast_ordinal(int *header, int player, int creature) {
    // A completed cast proves SOME even if the earlier exact count is unknown.
    header[H_SPELL_ACTIVITY0 + player] = 1;
    if (creature) {
        return 0;
    }
    int &count = header[H_NONCREATURE_CASTS0 + player];
    return count < 0 ? -1 : ++count;
}
