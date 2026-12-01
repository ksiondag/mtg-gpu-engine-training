// CR 603.7e/603.12: a resolving ability creates a separately resolving
// reflexive trigger. Its controller/source are the parent's, even if it left.
__device__ bool reflexive_entry(const EffectState &state, int ability, int filter) {
    const int *frame = effect_frame(state);
    if (frame[FR_ABILITY] != ability || frame[FR_TARGET_FILTER] != filter) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    return true;
}

__device__ bool queue_reflexive_trigger(
    const EffectState &state, int program, int ability, int filter) {
    int *header = state.header;
    const int *parent = effect_frame(state);
    int index = free_pending_slot(state.pending, 0);
    if (program < 0 || ability <= 0 || filter < 0 || parent[FR_CONTROLLER] < 0 ||
        parent[FR_CONTROLLER] >= PLAYER_COUNT) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    if (index < 0 || header[H_PENDING_COUNT] >= QUEUE || header[H_NEXT_INSTANCE] == 2147483647 ||
        (state.tracing && (header[H_TRACE_COUNT] < 0 || header[H_TRACE_COUNT] >= TRACES))) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    int *child = state.pending + index * FRAME_WORDS;
    for (int word = 0; word < FRAME_WORDS; ++word) {
        child[word] = 0;
    }
    child[FR_VALID] = 1;
    child[FR_ABILITY_KIND] = STACK_ABILITY_KIND_TRIGGERED;
    child[FR_INSTANCE] = header[H_NEXT_INSTANCE]++;
    child[FR_SOURCE] = parent[FR_SOURCE];
    child[FR_INCARNATION] = parent[FR_INCARNATION];
    child[FR_CONTROLLER] = parent[FR_CONTROLLER];
    child[FR_ABILITY] = ability;
    child[FR_PROGRAM] = program;
    child[FR_TARGET_FILTER] = filter;
    child[FR_EVENT_SUBJECT] = parent[FR_SOURCE];
    child[FR_EVENT_SUBJECT_INCARNATION] = parent[FR_INCARNATION];
    child[FR_EVENT_GROUP] = header[H_BOUNDARY_GROUP];
    ++header[H_PENDING_COUNT];
    trace(header, state.logs, T_TRIGGER, child[FR_SOURCE], child[FR_INCARNATION],
        child[FR_INSTANCE], ability, child[FR_EVENT_SUBJECT], child[FR_EVENT_GROUP], state.tracing);
    return header[H_MODE] != M_ERROR;
}

__device__ bool queue_reflexive_program(
    const EffectState &state, const int *programs, int count, int child) {
    if (child < 0 || child >= count || programs[child * PROGRAM_WORDS] != OP_REFLEXIVE_ENTRY) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    const int *entry = programs + child * PROGRAM_WORDS;
    return queue_reflexive_trigger(state, child, entry[1], entry[2]);
}

// The outcome is scoped to this resolving frame, never the turn's discard history.
__device__ bool queue_discard_reflexive_trigger(
    const EffectState &state, int program, int ability, int filter) {
    int amount = effect_frame(state)[FR_EFFECT_DISCARD_NONLAND_COUNT];
    if (amount < 0 || amount > 2 || filter != (TARGET_FILTER_CREATURE | TARGET_FLAG_OPTIONAL)) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    if (!amount) {
        return true;
    }
    int instance = state.header[H_NEXT_INSTANCE];
    if (!queue_reflexive_trigger(state, program, ability, filter)) {
        return false;
    }
    for (int index = 0; index < QUEUE; ++index) {
        int *child = state.pending + index * FRAME_WORDS;
        if (child[FR_VALID] && child[FR_INSTANCE] == instance) {
            child[FR_TARGET_GROUP_LIMIT] = amount;
            child[FR_SECONDARY_TARGET_FILTER] = amount == 2 ? filter : 0;
            return true;
        }
    }
    fail(state.header, ERR_PROGRAM);
    return false;
}

__device__ bool queue_discard_reflexive_program(
    const EffectState &state, const int *programs, int count, int child) {
    if (child < 0 || child >= count || programs[child * PROGRAM_WORDS] != OP_REFLEXIVE_ENTRY) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    const int *entry = programs + child * PROGRAM_WORDS;
    return queue_discard_reflexive_trigger(state, child, entry[1], entry[2]);
}
