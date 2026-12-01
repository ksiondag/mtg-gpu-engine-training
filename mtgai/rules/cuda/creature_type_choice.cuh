// Canonical resolution-time creature choice (CR 205.3m, 608.2d).
__device__ bool effect_choose_creature_type(const EffectState &state) {
    int *header = state.header;
    const int *frame = effect_frame(state);
    if (!header[H_CHOICE_KIND]) {
        begin_resolution_choice(*state.actions, CHOICE_KIND_CREATURE_TYPE, frame[FR_CONTROLLER],
            frame[FR_INSTANCE], frame[FR_SOURCE], frame[FR_INCARNATION]);
        return false;
    }
    if (header[H_CHOICE_KIND] != CHOICE_KIND_CREATURE_TYPE ||
        header[H_CHOICE_FRAME] != frame[FR_INSTANCE] ||
        header[H_CHOICE_PLAYER] != frame[FR_CONTROLLER] ||
        header[H_CHOICE_SUBJECT] != frame[FR_SOURCE] ||
        header[H_CHOICE_SUBJECT_INCARNATION] != frame[FR_INCARNATION] ||
        header[H_CHOICE_ANSWER] < CREATURE_TYPE_ID_FIRST ||
        header[H_CHOICE_ANSWER] >= CREATURE_TYPE_ID_FIRST + CREATURE_TYPE_ID_COUNT) {
        fail(header, ERR_STALE);
        return false;
    }
    header[H_VALUE] = header[H_CHOICE_ANSWER];
    finish_resolution_choice(header);
    return true;
}

__device__ bool effect_destroy_except_chosen_creature_type(const EffectState &state) {
    int chosen = state.header[H_VALUE];
    if (chosen < CREATURE_TYPE_ID_FIRST ||
        chosen >= CREATURE_TYPE_ID_FIRST + CREATURE_TYPE_ID_COUNT) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    return move_matching_permanents(state, TYPE_CREATURE, Z_GRAVEYARD, true, chosen);
}
