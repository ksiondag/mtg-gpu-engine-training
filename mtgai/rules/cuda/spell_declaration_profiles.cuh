// Maintained declaration-table identity and constructor capability, not legality.
// Native read-only queries and autonomous constructors share these exact readers.
__device__ __forceinline__ bool spell_declaration_matches(const int *row, int definition) {
    return row[SPELL_MODE_DEFINITION] == definition && !row[SPELL_MODE_TRIGGER_PARENT] &&
           row[SPELL_MODE_SELECTED_MODES] != 0;
}

__device__ __forceinline__ bool spell_declaration_untargeted(const int *row) {
    return !row[SPELL_MODE_TARGET_FILTER] && !row[SPELL_MODE_SECONDARY_TARGET_FILTER] &&
           !row[SPELL_MODE_THIRD_TARGET_FILTER] && !row[SPELL_MODE_FOURTH_TARGET_FILTER] &&
           !row[SPELL_MODE_FIFTH_TARGET_FILTER];
}

// Constructor shape only. The native query validates the actual primary target.
// Later independent target roles remain a separate constructor capability.
__device__ __forceinline__ bool spell_declaration_primary_only(const int *row) {
    return !row[SPELL_MODE_SECONDARY_TARGET_FILTER] && !row[SPELL_MODE_THIRD_TARGET_FILTER] &&
           !row[SPELL_MODE_FOURTH_TARGET_FILTER] && !row[SPELL_MODE_FIFTH_TARGET_FILTER];
}

__device__ __forceinline__ int spell_declaration_index(
    const int *modes, int count, int definition, int selection) {
    for (int index = 0; index < count; ++index) {
        const int *row = modes + index * SPELL_MODE_WORDS;
        if (spell_declaration_matches(row, definition) && row[SPELL_MODE_SELECTION] == selection) {
            return index;
        }
    }
    return -1;
}

__device__ __forceinline__ int spell_declaration_ordinal(const int *modes, int index) {
    int definition = modes[index * SPELL_MODE_WORDS + SPELL_MODE_DEFINITION];
    int ordinal = 1;
    for (int prior = 0; prior < index; ++prior) {
        ordinal += spell_declaration_matches(modes + prior * SPELL_MODE_WORDS, definition);
    }
    return ordinal;
}

// Metadata row including the ordinary ability-zero target declaration. These
// word readers transport profiles; the native target service owns eligibility.
__device__ __forceinline__ int spell_target_declaration_index(
    const int *modes, int count, int definition, int selection) {
    for (int index = 0; index < count; ++index) {
        const int *row = modes + index * SPELL_MODE_WORDS;
        if (row[SPELL_MODE_DEFINITION] == definition && !row[SPELL_MODE_TRIGGER_PARENT] &&
            row[SPELL_MODE_SELECTION] == selection) {
            return index;
        }
    }
    return -1;
}

__device__ __forceinline__ int spell_declaration_target_filter(const int *row, int role) {
    return role == 0   ? row[SPELL_MODE_TARGET_FILTER]
           : role == 1 ? row[SPELL_MODE_SECONDARY_TARGET_FILTER]
                       : row[SPELL_MODE_THIRD_TARGET_FILTER + role - 2];
}

__device__ __forceinline__ int policy_announcement_target_word(int role, bool incarnation) {
    return role == 0   ? (incarnation ? ANN_TARGET_INCARNATION : ANN_TARGET)
           : role == 1 ? (incarnation ? ANN_SECONDARY_TARGET_INCARNATION : ANN_SECONDARY_TARGET)
                       : ANN_THIRD_TARGET + (role - 2) * 2 + int(incarnation);
}
