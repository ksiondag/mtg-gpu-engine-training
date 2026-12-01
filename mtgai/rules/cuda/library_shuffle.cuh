// CR701.20/701.24: one owner shuffle service, preserving opaque library order.
__device__ bool shuffle_owner_with_permanent(
    const EffectState &state, int source, int incarnation, int owner, bool present) {
    int *header = state.header;
    if (!require_single_library_bank(header, owner)) {
        return false;
    }
    const int *frame = effect_frame(state);
    LibraryView library;
    if (!inspect_library(
            header, state.objects, state.actions->turn_objects, state.slots, owner, library)) {
        return false;
    }
    int count = library.count + present;
    if (count > LIBRARY_SHUFFLE_CAPACITY || header[H_BOUNDARY_GROUP] == 2147483647 ||
        (present && incarnation == 2147483647)) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    if (present && (!validate_zone_movement(header, state.objects + source * OBJECT_WORDS,
                        Z_LIBRARY, state.actions->source_info) ||
                       !preflight_source_fact_space(*state.actions->source_info,
                           required_departure_facts(*state.actions->source_info, source)))) {
        return false;
    }
    int order[LIBRARY_SHUFFLE_CAPACITY];
    int filled = 0;
    bool fully_ordered = true;
    for (int slot = 1; slot < state.slots; ++slot) {
        if (state.objects[slot * OBJECT_WORDS + F_ZONE] == Z_LIBRARY &&
            state.objects[slot * OBJECT_WORDS + F_OWNER] == owner) {
            fully_ordered &=
                state.actions->turn_objects[slot * TURN_OBJECT_WORDS + TO_LIBRARY_RANK] >= 0;
            order[filled++] = slot;
        }
    }
    if (present) {
        order[filled++] = source;
    }
    unsigned int random = (unsigned int)header[H_SHUFFLE_RNG];
    if (fully_ordered) {
        for (int index = count - 1; index > 0; --index) {
            int other = 0;
            if (!shuffle_below(random, index + 1, other)) {
                fail(header, ERR_CAPACITY);
                return false;
            }
            int temporary = order[index];
            order[index] = order[other];
            order[other] = temporary;
        }
    } else {
        shuffle_random(random);
    }
    ++header[H_BOUNDARY_GROUP];
    begin_turn_events(header, CONT_RESOLVE_EFFECT);
    if (present) {
        move_object(header, state.objects, state.events, source, Z_LIBRARY,
            header[H_BOUNDARY_GROUP], state.logs, state.tracing, state.actions->source_info);
        if (header[H_MODE] == M_ERROR) {
            return false;
        }
        state.events[E_TURN_STEP] = header[H_TURN_STEP];
        state.events[E_TURN] = header[H_TURN];
    }
    for (int index = 0; index < count; ++index) {
        clear_library_interval(state.actions->turn_objects + order[index] * TURN_OBJECT_WORDS);
        state.actions->turn_objects[order[index] * TURN_OBJECT_WORDS + TO_LIBRARY_RANK] =
            fully_ordered ? index : -1;
    }
    header[H_SHUFFLE_RNG] = (int)random;
    turn_event(header, state.events, EV_LIBRARY_SHUFFLED, 0, 0, owner, -1);
    state.events[(header[H_EVENT_COUNT] - 1) * EVENT_WORDS + E_AMOUNT] = count;
    trace(header, state.logs, T_SHUFFLE, 0, 0, frame[FR_INSTANCE], count, fully_ordered,
        header[H_BOUNDARY_GROUP], state.tracing);
    header[H_MODE] = M_MATCH;
    return true;
}

// The original source can leave; its owner still shuffles (CR701.24c).
__device__ bool effect_shuffle_source_owner_library(const EffectState &state) {
    const int *frame = effect_frame(state);
    int source = frame[FR_SOURCE], incarnation = frame[FR_INCARNATION], owner = -1;
    if (!read_source_information(
            *state.actions->source_info, source, incarnation, state.slots, F_OWNER, owner)) {
        return false;
    }
    return shuffle_owner_with_permanent(state, source, incarnation, owner,
        live_source(state.objects, source, incarnation, state.slots));
}

// Targets have already passed ordinary revalidation. An illegal sole target
// never reaches this effect, so it does not cause an owner's shuffle.
__device__ bool effect_shuffle_target_owner_library(const EffectState &state) {
    const int *frame = effect_frame(state);
    if (no_target_selected(frame)) {
        return true;
    }
    int slot = frame[FR_TARGET], incarnation = frame[FR_TARGET_INCARNATION];
    if (!live_source(state.objects, slot, incarnation, state.slots)) {
        fail(state.header, ERR_STALE);
        return false;
    }
    int owner = state.objects[slot * OBJECT_WORDS + F_OWNER];
    if (owner < 0 || owner >= PLAYER_COUNT) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    return shuffle_owner_with_permanent(state, slot, incarnation, owner, true);
}
