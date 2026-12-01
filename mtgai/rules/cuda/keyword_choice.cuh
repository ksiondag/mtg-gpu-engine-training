// CR 608.2d: choose a represented keyword while the source's ability resolves.
// The typed choice envelope is per game; no priority window is opened here.
__device__ bool single_keyword(int value, int allowed) {
    return value > 0 && !(value & (value - 1)) && !(value & ~allowed);
}

// Shared resolving-context knowledge check. A departed lifetime is an ordinary
// no-op for the effect producer, and cannot expose a pending answer domain.
__device__ int source_keyword_context(
    const ActionState &state, int allowed, int source, int incarnation) {
    if (allowed <= 0 || (allowed & ~KEYWORD_MASK)) {
        return -ERR_PROGRAM;
    }
    if (!live_source(state.objects, source, incarnation, state.slots)) {
        return 0;
    }
    const int *stats = state.stats + source * STAT_WORDS;
    if (!current_keywords_known(stats) || stats[STAT_INCARNATION] != incarnation) {
        return -ERR_UNKNOWN;
    }
    return 1;
}

__device__ bool effect_choose_source_keyword(const EffectState &state, int allowed) {
    int *header = state.header;
    const int *frame = effect_frame(state);
    int source = frame[FR_SOURCE], incarnation = frame[FR_INCARNATION];
    int context = source_keyword_context(*state.actions, allowed, source, incarnation);
    if (context < 0) {
        fail(header, -context);
        return false;
    }
    if (!context) {
        return true;
    }
    if (!header[H_CHOICE_KIND]) {
        if (begin_resolution_choice(*state.actions, CHOICE_KIND_KEYWORD, frame[FR_CONTROLLER],
                frame[FR_INSTANCE], source, incarnation)) {
            header[H_CHOICE_FILTER] = allowed;
        }
        return false;
    }
    if (header[H_CHOICE_KIND] != CHOICE_KIND_KEYWORD || header[H_CHOICE_FILTER] != allowed ||
        header[H_CHOICE_FRAME] != frame[FR_INSTANCE] ||
        header[H_CHOICE_PLAYER] != frame[FR_CONTROLLER] || header[H_CHOICE_SUBJECT] != source ||
        header[H_CHOICE_SUBJECT_INCARNATION] != incarnation ||
        !single_keyword(header[H_CHOICE_ANSWER], allowed)) {
        fail(header, ERR_STALE);
        return false;
    }
    if (!grant_keywords(state, source, incarnation, header[H_CHOICE_ANSWER])) {
        return false;
    }
    header[H_CHOICE_FILTER] = 0;
    finish_resolution_choice(header);
    return true;
}

// Exact ordinary answer-consumer preflight. No world mutation or resolving
// effect allocation occurs here; grant capacity remains downstream.
__device__ int preflight_keyword_choice(const ActionState &state, const int *command) {
    const int *header = state.header;
    if (header[H_CHOICE_KIND] != CHOICE_KIND_KEYWORD || command[C_KIND] != CMD_CHOOSE_RESOLUTION ||
        !resolution_choice_identity(
            state, command[RESOLUTION_CHOICE_CMD_PLAYER], command[RESOLUTION_CHOICE_CMD_REQUEST]) ||
        !single_keyword(command[RESOLUTION_CHOICE_CMD_VALUE], header[H_CHOICE_FILTER])) {
        return ERR_COMMAND;
    }
    if (!live_source(state.objects, header[H_CHOICE_SUBJECT], header[H_CHOICE_SUBJECT_INCARNATION],
            state.slots)) {
        return ERR_STALE;
    }
    return 0;
}

__device__ void apply_keyword_choice(const ActionState &state, const int *command) {
    int error = preflight_keyword_choice(state, command);
    if (error) {
        fail(state.header, error);
        return;
    }
    int *header = state.header;
    header[H_CHOICE_ANSWER] = command[RESOLUTION_CHOICE_CMD_VALUE];
    ++header[H_COMMAND];
    header[H_MODE] = M_RESOLVE;
}
