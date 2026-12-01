// Modal placement legality is shared by command commit and policy enumeration.
// 1 is legal, 0 impossible, -1 unknown information, -2 an invalid target program.
__device__ int trigger_mode_choice(const int *header, const int *objects, const int *stack,
    const int *stats, const int *modes, int mode_count, int index, int player, int slots,
    const PublicCardTypesView &definitions, const int *combat, const int *turn_objects) {
    if (header[H_MODE] != M_TRIGGER_MODE || !header[H_STACK_COUNT] || index < 0 ||
        index >= mode_count) {
        return 0;
    }
    const int *item = stack + (header[H_STACK_COUNT] - 1) * FRAME_WORDS;
    const int *mode = modes + index * SPELL_MODE_WORDS;
    if (!item[FR_MODAL_PARENT] || mode[SPELL_MODE_TRIGGER_PARENT] != item[FR_MODAL_PARENT] ||
        player != item[FR_CONTROLLER]) {
        return 0;
    }
    int candidate[FRAME_WORDS];
    for (int word = 0; word < FRAME_WORDS; ++word) {
        candidate[word] = item[word];
    }
    candidate[FR_TARGET_FILTER] = mode[SPELL_MODE_TARGET_FILTER];
    if (!candidate[FR_TARGET_FILTER] || optional_target(candidate[FR_TARGET_FILTER])) {
        return 1;
    }
    // CR603.3c: an impossible targeted mode cannot be selected to drop a trigger.
    bool possible = false;
    for (int slot = 1; slot < slots + PLAYER_COUNT; ++slot) {
        int target = slot < slots ? slot : TARGET_SELECTION_PLAYER0 - (slot - slots);
        int legal = legal_target(candidate, objects, target, slots, stats, definitions,
            {header, stack, combat, turn_objects});
        if (legal < 0) {
            return legal;
        }
        possible |= legal == 1;
    }
    return possible ? 1 : 0;
}

extern "C" __global__ void rules_policy_mode_query(const int *headers, const int *objects,
    const int *stack, const int *stats, const int *modes, int mode_count, const int *definitions,
    int definition_count, const int *colors, const int *combat, const int *turn_objects,
    signed char *eligible, int games, int slots) {
    int row = blockIdx.x * blockDim.x + threadIdx.x;
    if (row >= games * mode_count) {
        return;
    }
    int game = row / mode_count;
    const int *header = headers + game * HEADER_WORDS;
    const int *frames = stack + game * QUEUE * FRAME_WORDS;
    int actor = header[H_STACK_COUNT]
                    ? frames[(header[H_STACK_COUNT] - 1) * FRAME_WORDS + FR_CONTROLLER]
                    : -1;
    eligible[row] = trigger_mode_choice(header, objects + (long long)game * slots * OBJECT_WORDS,
        frames, stats + (long long)game * slots * STAT_WORDS, modes, mode_count, row % mode_count,
        actor, slots, {definitions, definition_count, colors},
        combat + (long long)game * slots * COMBAT_WORDS,
        turn_objects + (long long)game * slots * TURN_OBJECT_WORDS);
}
