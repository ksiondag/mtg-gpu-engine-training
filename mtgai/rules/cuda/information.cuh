// A public graveyard card has a fresh identity after zone change. Never use
// a prior battlefield lifetime's type/keyword/PT row as its current facts.
__device__ int current_public_card_types(
    const int *object, const int *stats, const PublicCardTypesView &definitions) {
    if (object[F_DEFINITION] <= 0) {
        return -1;
    }
    if (stats && stats[STAT_INCARNATION] == object[F_INCARNATION] && stats[STAT_TYPES] >= 0) {
        return stats[STAT_TYPES];
    }
    if (object[F_DEFINITION] != object[F_PRINTED_DEFINITION]) {
        return -1;
    }
    const int *printed =
        find_card_definition(definitions.rows, definitions.count, object[F_DEFINITION]);
    if (printed) {
        return printed[CARD_TYPES];
    }
    for (int index = 0; index < definitions.search_count; ++index) {
        const int *row = definitions.search_rows + index * SEARCH_DEFINITION_WORDS;
        if (row[SEARCH_DEF_DEFINITION] == object[F_DEFINITION]) {
            return row[SEARCH_DEF_TYPES];
        }
    }
    return -1;
}

// Metadata can establish a public card's types without admitting its effects.
// A changed copiable face requires same-lifetime information instead.
__device__ int public_card_types_with_search_metadata(const ActionState &state, int slot) {
    const int *object = state.objects + slot * OBJECT_WORDS;
    int types = current_public_card_types(
        object, state.stats + slot * STAT_WORDS, {state.definitions, state.definition_count});
    if (types >= 0 || object[F_DEFINITION] != object[F_PRINTED_DEFINITION]) {
        return types;
    }
    int low = 0, high = state.search_definition_count;
    while (low < high) {
        int middle = low + (high - low) / 2;
        if (state.search_definitions[middle * SEARCH_DEFINITION_WORDS + SEARCH_DEF_DEFINITION] <
            object[F_DEFINITION]) {
            low = middle + 1;
        } else {
            high = middle;
        }
    }
    return low < state.search_definition_count &&
                   state.search_definitions[low * SEARCH_DEFINITION_WORDS +
                                            SEARCH_DEF_DEFINITION] == object[F_DEFINITION]
               ? state.search_definitions[low * SEARCH_DEFINITION_WORDS + SEARCH_DEF_TYPES]
               : -1;
}

// Resolution-local object information, shared by effect programs. No priority
// or nested resolution occurs while this snapshot is in use (CR 608.2h).
__device__ int snapshot_traits_match(const int *stats, int required_types, int traits) {
    int permanent = TYPE_ARTIFACT | TYPE_CREATURE | TYPE_ENCHANTMENT | TYPE_LAND |
                    TYPE_PLANESWALKER | TYPE_BATTLE;
    if (required_types < 0 || (required_types & ~permanent) || traits < 0 ||
        (traits & ~TARGET_TRAIT_LEGENDARY)) {
        return -2;
    }
    if (required_types && stats[STAT_TYPES] < 0) {
        return -1;
    }
    if ((stats[STAT_TYPES] & required_types) != required_types) {
        return 0;
    }
    if (traits & TARGET_TRAIT_LEGENDARY) {
        if (stats[STAT_LEGENDARY] < 0) {
            return -1;
        }
        if (!stats[STAT_LEGENDARY]) {
            return 0;
        }
    }
    return 1;
}

__device__ bool capture_target_information(
    const EffectState &state, int required_types, int traits) {
    const int *frame = effect_frame(state);
    int slot = frame[FR_TARGET];
    if (no_target_selected(frame)) {
        state.actions->snapshot[SNAP_VALID] = 0;
        return true;
    }
    if (!live_source(state.objects, slot, frame[FR_TARGET_INCARNATION], state.slots)) {
        fail(state.header, ERR_STALE);
        return false;
    }
    const int *combat = state.actions->combat + slot * COMBAT_WORDS;
    const int *stats = state.stats + slot * STAT_WORDS;
    if (required_types || traits) {
        int result = snapshot_traits_match(stats, required_types, traits);
        if (stats[STAT_INCARNATION] != frame[FR_TARGET_INCARNATION] || result < 0) {
            fail(state.header, result == -2 ? ERR_PROGRAM : ERR_UNKNOWN);
            return false;
        }
    } else if (!combat[CB_KNOWN] || combat[CB_INCARNATION] != frame[FR_TARGET_INCARNATION] ||
               combat[CB_ATTACKING] < 0 || !current_pt_known(stats) ||
               stats[STAT_INDESTRUCTIBLE] < 0) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    int *snapshot = state.actions->snapshot;
    snapshot[SNAP_VALID] = 1;
    snapshot[SNAP_SLOT] = slot;
    snapshot[SNAP_INCARNATION] = frame[FR_TARGET_INCARNATION];
    for (int word = 0; word < OBJECT_WORDS; ++word) {
        snapshot[SNAPSHOT_OBJECT + word] = state.objects[slot * OBJECT_WORDS + word];
    }
    // The snapshot owns a frozen historical stat prefix, independent of
    // appended current-only characteristics with no departed-source consumer.
    for (int word = 0; word < SNAPSHOT_COMBAT - SNAPSHOT_STAT; ++word) {
        snapshot[SNAPSHOT_STAT + word] = stats[word];
    }
    for (int word = 0; word < COMBAT_WORDS; ++word) {
        snapshot[SNAPSHOT_COMBAT + word] = combat[word];
    }
    return true;
}

__device__ const int *target_information(const EffectState &state) {
    const int *frame = effect_frame(state);
    const int *snapshot = state.actions->snapshot;
    if (!snapshot[SNAP_VALID] || snapshot[SNAP_SLOT] != frame[FR_TARGET] ||
        snapshot[SNAP_INCARNATION] != frame[FR_TARGET_INCARNATION]) {
        fail(state.header, ERR_STALE);
        return nullptr;
    }
    return snapshot;
}

__device__ bool effect_read_snapshot_traits(
    const EffectState &state, int required_types, int traits) {
    const int *snapshot = target_information(state);
    if (!snapshot) {
        return false;
    }
    int result = snapshot_traits_match(snapshot + SNAPSHOT_STAT, required_types, traits);
    if (result < 0) {
        fail(state.header, result == -2 ? ERR_PROGRAM : ERR_UNKNOWN);
        return false;
    }
    state.header[H_VALUE] = result;
    return true;
}

__device__ bool effect_read_attacking(const EffectState &state) {
    if (no_target_selected(effect_frame(state))) {
        state.header[H_VALUE] = 0;
        return true;
    }
    const int *snapshot = target_information(state);
    if (!snapshot) {
        return false;
    }
    state.header[H_VALUE] = snapshot[SNAPSHOT_COMBAT + CB_ATTACKING];
    return true;
}

// A destruction operation may use captured resolution-entry information or
// current information. This does not require creature combat/P/T for a PW.
__device__ bool effect_destroy_target(const EffectState &state, int information) {
    const int *frame = effect_frame(state);
    if (no_target_selected(frame)) {
        return true;
    }
    int slot = frame[FR_TARGET], incarnation = frame[FR_TARGET_INCARNATION], indestructible = -1;
    if (information == TARGET_INFO_SNAPSHOT) {
        const int *snapshot = target_information(state);
        if (!snapshot) {
            return false;
        }
        slot = snapshot[SNAP_SLOT];
        incarnation = snapshot[SNAP_INCARNATION];
        indestructible = current_indestructible(snapshot + SNAPSHOT_STAT);
    } else if (information == TARGET_INFO_CURRENT) {
        if (!live_source(state.objects, slot, incarnation, state.slots)) {
            fail(state.header, ERR_STALE);
            return false;
        }
        const int *stats = state.stats + slot * STAT_WORDS;
        if (stats[STAT_INCARNATION] != incarnation) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
        indestructible = current_indestructible(stats);
    } else {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    if (indestructible < 0) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    if (indestructible) {
        return true;
    }
    if (!live_source(state.objects, slot, incarnation, state.slots)) {
        fail(state.header, ERR_STALE);
        return false;
    }
    if (!validate_zone_movement(state.header, state.objects + slot * OBJECT_WORDS, Z_GRAVEYARD,
            state.actions->source_info)) {
        return false;
    }
    // One departure emits one movement trace. Refuse before LKI/event/object
    // mutation, including when the caller exhausts the trace buffer mid-spell.
    if (state.tracing &&
        (state.header[H_TRACE_COUNT] < 0 || state.header[H_TRACE_COUNT] >= TRACES)) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    begin_turn_events(state.header, CONT_RESOLVE_EFFECT);
    move_object(state.header, state.objects, state.events, slot, Z_GRAVEYARD,
        state.header[H_BOUNDARY_GROUP], state.logs, state.tracing, state.actions->source_info);
    state.events[E_TURN_STEP] = state.header[H_TURN_STEP];
    state.events[E_TURN] = state.header[H_TURN];
    if (state.header[H_MODE] != M_ERROR) {
        state.header[H_MODE] = M_MATCH;
    }
    return state.header[H_MODE] != M_ERROR;
}

__device__ bool effect_draw_controller(const EffectState &state) {
    if (no_target_selected(effect_frame(state))) {
        return true;
    }
    const int *snapshot = target_information(state);
    if (!snapshot) {
        return false;
    }
    int player = snapshot[SNAPSHOT_OBJECT + F_CONTROLLER];
    bool completed = draw_card_for(*state.actions, player, CONT_RESOLVE_EFFECT);
    if (!completed && state.header[H_MODE] != M_ERROR) {
        state.header[H_MODE] = M_EFFECT_DRAW;
    }
    return completed;
}

// Announcement history is independent of current source zone/lifetime and exit tags.
// A copied or otherwise explicitly uncast spell has a known negative answer.
__device__ bool effect_read_cast_origin(const EffectState &state, int origin) {
    const int *frame = effect_frame(state);
    int recorded = frame[FR_CAST_ORIGIN];
    if (!frame[FR_SPELL] || origin <= Z_VOID || origin > Z_OUTSIDE ||
        recorded < CAST_ORIGIN_UNCAST || recorded > Z_OUTSIDE + 1) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    if (recorded == CAST_ORIGIN_UNKNOWN) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    state.header[H_VALUE] = recorded == origin + 1;
    return true;
}

// A controller draw does not require a target-information snapshot.
__device__ bool effect_draw_frame_controller(const EffectState &state) {
    int player = effect_frame(state)[FR_CONTROLLER];
    if (player < 0 || player >= PLAYER_COUNT) {
        fail(state.header, ERR_COMMAND);
        return false;
    }
    bool completed = draw_card_for(*state.actions, player, CONT_RESOLVE_EFFECT);
    if (!completed && state.header[H_MODE] != M_ERROR) {
        state.header[H_MODE] = M_EFFECT_DRAW;
    }
    return completed;
}

// Player selections retain the frame's announced target across draw continuations.
__device__ bool effect_draw_target_player(const EffectState &state) {
    int player = target_player(effect_frame(state)[FR_TARGET]);
    if (player < 0) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    bool completed = draw_card_for(*state.actions, player, CONT_RESOLVE_EFFECT);
    if (!completed && state.header[H_MODE] != M_ERROR) {
        state.header[H_MODE] = M_EFFECT_DRAW;
    }
    return completed;
}

// Ordinary life loss uses no damage packet or positive-gain occurrence. SBAs wait
// for the complete resolving frame, including earlier failed draw attempts.
__device__ bool effect_lose_target_player_life(const EffectState &state, int amount) {
    int player = target_player(effect_frame(state)[FR_TARGET]);
    if (player < 0 || amount < 0) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    return apply_life_change(state.header, player, -(long long)amount);
}

// Resolution effects belong to the frame controller and create no player target.
__device__ bool effect_lose_controller_life(const EffectState &state, int amount) {
    int player = effect_frame(state)[FR_CONTROLLER];
    if (player < 0 || player >= PLAYER_COUNT || amount < 0) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    return apply_life_change(state.header, player, -(long long)amount);
}

// CR 611.2c/514.2: this player permission survives its spell and evaluates current
// recipients only when an activation is attempted. Repeated grants are idempotent.
__device__ bool effect_grant_loyalty_instant(const EffectState &state, int subtypes) {
    int player = effect_frame(state)[FR_CONTROLLER];
    if (player < 0 || player >= PLAYER_COUNT || subtypes <= 0) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    state.header[H_LOYALTY_INSTANT_SUBTYPES0 + player] |= subtypes;
    return true;
}

// CR 608.2h: this query reads the current target at resolution, never its printing
// or a remembered announcement-time type. Independent calls compose type tests.
__device__ bool effect_read_target_traits(
    const EffectState &state, int required_types, int traits) {
    const int *frame = effect_frame(state);
    if (no_target_selected(frame)) {
        state.header[H_VALUE] = 0;
        return true;
    }
    if (!live_source(state.objects, frame[FR_TARGET], frame[FR_TARGET_INCARNATION], state.slots)) {
        fail(state.header, ERR_STALE);
        return false;
    }
    const int *stats = state.stats + frame[FR_TARGET] * STAT_WORDS;
    int result = snapshot_traits_match(stats, required_types, traits);
    if (stats[STAT_INCARNATION] != frame[FR_TARGET_INCARNATION] || result < 0) {
        fail(state.header, result == -2 ? ERR_PROGRAM : ERR_UNKNOWN);
        return false;
    }
    state.header[H_VALUE] = int(result == 1);
    return true;
}
