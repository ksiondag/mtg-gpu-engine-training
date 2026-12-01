// CR 610.3: lifetime-bound exile followed by a second one-shot return. These
// dedicated per-game header rows never share mutable storage between games.
__device__ int *zone_duration(int *header, int index) {
    return header + ZONE_DURATION_HEADER + index * ZONE_DURATION_WORDS;
}

__device__ bool duration_target(const ActionState &state, const int *row) {
    return source_in_zone(
        state.objects, row[ZD_TARGET], row[ZD_TARGET_INCARNATION], state.slots, Z_EXILE);
}

__device__ bool duration_ended(const ActionState &state, const int *row) {
    return row[ZD_SOURCE] && !source_in_zone(state.objects, row[ZD_SOURCE],
                                 row[ZD_SOURCE_INCARNATION], state.slots, Z_BATTLEFIELD);
}

__device__ bool effect_exile_target_until_source_leaves(const EffectState &state) {
    int *header = state.header;
    const int *frame = state.stack + (header[H_STACK_COUNT] - 1) * FRAME_WORDS;
    // CR 610.3b: a returned source is a different object; control/type changes
    // to the original battlefield lifetime do not end the duration.
    if (!source_in_zone(
            state.objects, frame[FR_SOURCE], frame[FR_INCARNATION], state.slots, Z_BATTLEFIELD)) {
        return true;
    }
    int target = frame[FR_TARGET];
    if (!source_in_zone(
            state.objects, target, frame[FR_TARGET_INCARNATION], state.slots, Z_BATTLEFIELD)) {
        fail(header, ERR_STALE);
        return false;
    }
    const int *object = state.objects + target * OBJECT_WORDS;
    if (object[F_OWNER] < 0 || object[F_OWNER] >= PLAYER_COUNT || object[F_TOKEN] < 0 ||
        object[F_TOKEN] > 1) {
        fail(header, ERR_UNKNOWN);
        return false;
    }
    int available = -1;
    for (int index = 0; index < ZONE_DURATIONS; ++index) {
        int *row = zone_duration(header, index);
        if (!row[ZD_SOURCE] || !duration_target(*state.actions, row)) {
            available = index;
            break;
        }
    }
    if (available < 0 || object[F_INCARNATION] == 2147483647 ||
        header[H_BOUNDARY_GROUP] == 2147483647) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    if (!validate_zone_movement(header, object, Z_EXILE, state.actions->source_info) ||
        !preflight_source_fact_space(*state.actions->source_info,
            required_departure_facts(*state.actions->source_info, target))) {
        return false;
    }
    begin_turn_events(header, CONT_RESOLVE_EFFECT);
    ++header[H_BOUNDARY_GROUP];
    move_object(header, state.objects, state.events, target, Z_EXILE, header[H_BOUNDARY_GROUP],
        state.logs, state.tracing, state.actions->source_info);
    if (header[H_MODE] == M_ERROR) {
        return false;
    }
    int *row = zone_duration(header, available);
    row[ZD_SOURCE] = frame[FR_SOURCE];
    row[ZD_SOURCE_INCARNATION] = frame[FR_INCARNATION];
    row[ZD_TARGET] = target;
    row[ZD_TARGET_INCARNATION] = state.objects[target * OBJECT_WORDS + F_INCARNATION];
    row[ZD_READY] = 0;
    row[ZD_TAPPED] = 0;
    row[ZD_COLOR] = -1;
    state.events[E_TURN_STEP] = header[H_TURN_STEP];
    state.events[E_TURN] = header[H_TURN];
    header[H_MODE] = M_MATCH;
    return true;
}

// Called only after every event of the committed group has been matched and
// old-world subscriptions refreshed. A return cannot join a running destroy-all
// loop or use the departed sources' lookback membership for its entry events.
__device__ bool schedule_zone_returns(const ActionState &state) {
    bool needed = false;
    for (int index = 0; index < ZONE_DURATIONS; ++index) {
        int *row = zone_duration(state.header, index);
        if (row[ZD_SOURCE] && !duration_target(state, row)) {
            row[ZD_SOURCE] = 0;
        }
        needed |= duration_ended(state, row);
    }
    if (needed) {
        // Internal MOVE_GROUP inputs carry their own committed group identity.
        // Allocate the return group after that actual event, even when it is
        // newer than the scalar boundary counter imported with the root.
        for (int index = 0; index < state.header[H_EVENT_COUNT]; ++index) {
            state.header[H_BOUNDARY_GROUP] =
                max(state.header[H_BOUNDARY_GROUP], state.events[index * EVENT_WORDS + E_GROUP]);
        }
        state.header[H_MODE] = M_ZONE_RETURN;
    }
    return needed;
}

__device__ void process_zone_returns(const ActionState &state) {
    int *header = state.header;
    PreparedPermanentEntry entries[ZONE_DURATIONS];
    int rows[ZONE_DURATIONS];
    int count = 0;
    EntryReservations reservations = {};
    // Rebuild transient plans on resume against the unchanged pre-entry world.
    // Only existing frozen color answers persist; copy answers use the shared
    // lifetime-bound entry transaction. No member commits before all prepare.
    for (int index = 0; index < ZONE_DURATIONS; ++index) {
        int *row = zone_duration(header, index);
        if (!duration_ended(state, row) || !duration_target(state, row)) {
            continue;
        }
        const int *object = state.objects + row[ZD_TARGET] * OBJECT_WORDS;
        if (object[F_TOKEN] == 1) {
            continue;
        }
        if (object[F_TOKEN] != 0 || object[F_OWNER] < 0 || object[F_OWNER] >= PLAYER_COUNT) {
            fail(header, ERR_UNKNOWN);
            return;
        }
        int color = row[ZD_READY] && row[ZD_COLOR] >= 0 ? row[ZD_COLOR] : -3;
        if (!prepare_ordinary_entry(state, row[ZD_TARGET], object[F_OWNER], reservations,
                entries[count], nullptr, 0, 0, nullptr, color)) {
            return;
        }
        PreparedPermanentEntry &entry = entries[count];
        if (row[ZD_READY]) {
            entry.tapped = row[ZD_TAPPED];
            entry.counters = row[ZD_COUNTER_AMOUNT];
        } else {
            row[ZD_TAPPED] = entry.tapped;
            row[ZD_COUNTER_AMOUNT] = entry.counters;
            row[ZD_COLOR] = entry.color;
            row[ZD_READY] = 1;
        }
        if (entry.definition[CARD_ENTRY_COLOR_CHOICE] && color == -3) {
            finish_resolution_choice(header);
        }
        rows[count++] = index;
    }
    if ((reservations.events && header[H_BOUNDARY_GROUP] == 2147483647) ||
        !validate_entry_reservations(state, reservations)) {
        if (header[H_MODE] != M_ERROR) {
            fail(header, ERR_CAPACITY);
        }
        return;
    }
    int continuation = header[H_CONTINUATION];
    begin_turn_events(header, continuation);
    if (reservations.events) {
        ++header[H_BOUNDARY_GROUP];
    }
    for (int index = 0; index < count; ++index) {
        commit_ordinary_entry(state, entries[index], header[H_BOUNDARY_GROUP], 0);
        int *row = zone_duration(header, rows[index]);
        row[ZD_SOURCE] = row[ZD_READY] = 0;
    }
    for (int index = 0; index < ZONE_DURATIONS; ++index) {
        int *row = zone_duration(header, index);
        if (duration_ended(state, row)) {
            row[ZD_SOURCE] = row[ZD_READY] = 0;
        }
    }
    header[H_MODE] = M_MATCH;
}
