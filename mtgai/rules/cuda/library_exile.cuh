// Movement is already complete before any occurrence can reach the matcher.
// The existing instruction-local choice scratch holds only exact moved lifetimes;
// MILLED_FRAME/PC identify its owner until every packet has been published.
__device__ bool publish_library_exile_events(const EffectState &state) {
    int *header = state.header;
    begin_turn_events(header, CONT_RESOLVE_EFFECT);
    int count = 0;
    bool remaining = false;
    for (int slot = 1; slot < state.slots; ++slot) {
        int incarnation = state.actions->choice_options[slot];
        if (!incarnation) {
            continue;
        }
        if (count == EVENTS) {
            remaining = true;
            break;
        }
        const int *object = state.objects + slot * OBJECT_WORDS;
        if (object[F_ZONE] != Z_EXILE || object[F_INCARNATION] != incarnation) {
            fail(header, ERR_STALE);
            return false;
        }
        // These are the exact library departure facts of this already committed
        // lifetime, not a second movement or an inferred hidden library order.
        int departed[OBJECT_WORDS];
        for (int field = 0; field < OBJECT_WORDS; ++field) {
            departed[field] = object[field];
        }
        departed[F_ZONE] = Z_LIBRARY;
        departed[F_INCARNATION] = incarnation - 1;
        int *event = state.events + count++ * EVENT_WORDS;
        capture_zone_movement(
            header, event, departed, slot, Z_EXILE, header[H_VALUE], state.actions->source_info);
        event[E_PLAYER] = object[F_OWNER];
        event[E_TURN_STEP] = header[H_TURN_STEP];
        event[E_TURN] = header[H_TURN];
        state.actions->choice_options[slot] = 0;
    }
    header[H_EVENT_COUNT] = count;
    if (!remaining) {
        header[H_MILLED_FRAME] = 0;
        header[H_MILLED_PC] = 0;
    }
    header[H_MODE] = count ? M_MATCH : M_RESOLVE;
    return !remaining;
}

// Library membership is represented exactly; intermediate ranks may be unknown.
// Public movement observations reveal only exiled faces, never the retained bottom.
__device__ bool effect_exile_opponent_libraries_except_bottom(const EffectState &state) {
    int *header = state.header;
    int opponent = 1 - effect_frame(state)[FR_CONTROLLER];
    if (!require_single_library_bank(header, opponent)) {
        return false;
    }
    if (header[H_MILLED_FRAME] == effect_frame(state)[FR_INSTANCE] &&
        header[H_MILLED_PC] == header[H_PC]) {
        return publish_library_exile_events(state);
    }
    const int controller = effect_frame(state)[FR_CONTROLLER];
    if (controller < 0 || controller >= PLAYER_COUNT) {
        fail(header, ERR_UNKNOWN);
        return false;
    }
    int slots[LIBRARY_SHUFFLE_CAPACITY], definitions[LIBRARY_SHUFFLE_CAPACITY],
        creatures[LIBRARY_SHUFFLE_CAPACITY], bottoms[PLAYER_COUNT] = {};
    int count = 0, consumed = 0, subscriptions = 0, facts = 0;
    for (int player = 0; player < PLAYER_COUNT; ++player) {
        if (player == controller) {
            continue;
        }
        LibraryView library;
        if (!inspect_library(
                header, state.objects, state.actions->turn_objects, state.slots, player, library)) {
            return false;
        }
        if (library.count <= 1) {
            continue;
        }
        int bottom = 0;
        for (int slot = 1; slot < state.slots; ++slot) {
            const int *object = state.objects + slot * OBJECT_WORDS;
            if (object[F_ZONE] == Z_LIBRARY && object[F_OWNER] == player &&
                state.actions->turn_objects[slot * TURN_OBJECT_WORDS + TO_LIBRARY_RANK] ==
                    library.count - 1) {
                bottom = slot;
            }
        }
        // If bottom rank was opaque, the complete event-time exile set identifies
        // its sole complement. This discloses neither bottom face nor middle order.
        if (!bottom) {
            if (library.count - 1 >
                header[H_PUBLIC_MOVE_COUNT] - header[H_PUBLIC_MOVE_INDEX] - consumed) {
                header[H_MODE] = M_PUBLIC_MOVE_OBSERVATION;
                return false;
            }
            for (int slot = 1; slot < state.slots; ++slot) {
                const int *object = state.objects + slot * OBJECT_WORDS;
                if (object[F_ZONE] != Z_LIBRARY || object[F_OWNER] != player) {
                    continue;
                }
                bool moved = false;
                for (int index = 0; index < library.count - 1; ++index) {
                    const int *fact =
                        state.actions->public_move_observations +
                        (header[H_PUBLIC_MOVE_INDEX] + consumed + index) * PUBLIC_MOVE_WORDS;
                    moved |= fact[PM_SLOT] == slot;
                }
                if (!moved) {
                    if (bottom) {
                        fail(header, ERR_COMMAND);
                        return false;
                    }
                    bottom = slot;
                }
            }
            if (!bottom) {
                fail(header, ERR_COMMAND);
                return false;
            }
        }
        if (!preflight_library_positions(*state.actions, player, &bottom, library.count - 1, 1)) {
            return false;
        }
        bottoms[player] = bottom;
        int first = count;
        for (int slot = 1; slot < state.slots; ++slot) {
            const int *object = state.objects + slot * OBJECT_WORDS;
            if (object[F_ZONE] == Z_LIBRARY && object[F_OWNER] == player && slot != bottom) {
                if (count == LIBRARY_SHUFFLE_CAPACITY) {
                    fail(header, ERR_CAPACITY);
                    return false;
                }
                slots[count++] = slot;
            }
        }
        // Facts may arrive in public event order; no ordering choice is imposed.
        for (int index = first; index < count; ++index) {
            int slot = slots[index];
            int definition = state.objects[slot * OBJECT_WORDS + F_DEFINITION];
            int creature = state.objects[slot * OBJECT_WORDS + F_CREATURE];
            if (header[H_PUBLIC_MOVE_INDEX] + consumed < header[H_PUBLIC_MOVE_COUNT]) {
                const int *fact = state.actions->public_move_observations +
                                  (header[H_PUBLIC_MOVE_INDEX] + consumed) * PUBLIC_MOVE_WORDS;
                int observed = fact[PM_SLOT], found = -1;
                for (int later = index; later < count; ++later) {
                    if (slots[later] == observed) {
                        found = later;
                    }
                }
                if (found < 0 || fact[PM_PLAYER] != player || fact[PM_FROM_ZONE] != Z_LIBRARY ||
                    fact[PM_TO_ZONE] != Z_EXILE ||
                    !source_in_zone(
                        state.objects, observed, fact[PM_INCARNATION], state.slots, Z_LIBRARY)) {
                    fail(header, ERR_STALE);
                    return false;
                }
                slots[found] = slot;
                slots[index] = slot = observed;
                const int *object = state.objects + slot * OBJECT_WORDS;
                definition = object[F_DEFINITION];
                creature = object[F_CREATURE];
                if (fact[PM_DEFINITION] <= 0 || fact[PM_CREATURE] < 0 || fact[PM_CREATURE] > 1 ||
                    (definition > 0 && definition != fact[PM_DEFINITION]) ||
                    (creature >= 0 && creature != fact[PM_CREATURE])) {
                    fail(header, ERR_COMMAND);
                    return false;
                }
                definition = fact[PM_DEFINITION];
                creature = fact[PM_CREATURE];
                ++consumed;
            } else if (definition <= 0 || creature < 0) {
                header[H_MODE] = M_PUBLIC_MOVE_OBSERVATION;
                return false;
            }
            if (state.objects[slot * OBJECT_WORDS + F_INCARNATION] >= 2147483647) {
                fail(header, ERR_CAPACITY);
                return false;
            }
            definitions[index] = definition;
            creatures[index] = creature;
            subscriptions += required_subscriptions(*state.actions, slot, definition);
            facts += required_departure_facts(*state.actions->source_info, slot);
        }
    }
    if (subscriptions > SUBSCRIPTIONS - header[H_SUBSCRIPTION_COUNT] ||
        (state.tracing && count > TRACES - header[H_TRACE_COUNT])) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    if (!preflight_source_fact_space(*state.actions->source_info, facts)) {
        return false;
    }
    if (!count) {
        return true;
    }
    if (header[H_BOUNDARY_GROUP] == 2147483647) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    for (int index = 0; index < count; ++index) {
        if (!retain_departing_source(*state.actions->source_info, slots[index])) {
            return false;
        }
    }
    // Freeze one semantic group, then commit every member before matching any.
    header[H_VALUE] = header[H_BOUNDARY_GROUP];
    for (int slot = 0; slot < state.slots; ++slot) {
        state.actions->choice_options[slot] = 0;
    }
    for (int index = 0; index < count; ++index) {
        int event[EVENT_WORDS];
        capture_zone_movement(header, event, state.objects + slots[index] * OBJECT_WORDS,
            slots[index], Z_EXILE, header[H_VALUE], state.actions->source_info);
        event[E_CREATURE] = creatures[index];
        commit_zone_movement(header, state.objects, event, state.logs, state.tracing);
        int *object = state.objects + slots[index] * OBJECT_WORDS;
        object[F_DEFINITION] = object[F_PRINTED_DEFINITION] = definitions[index];
        object[F_CREATURE] = object[F_PRINTED_CREATURE] = creatures[index];
        state.actions->turn_objects[slots[index] * TURN_OBJECT_WORDS + TO_LIBRARY_RANK] = -1;
        clear_library_interval(state.actions->turn_objects + slots[index] * TURN_OBJECT_WORDS);
        state.actions->choice_options[slots[index]] = object[F_INCARNATION];
    }
    for (int player = 0; player < PLAYER_COUNT; ++player) {
        if (bottoms[player]) {
            state.actions->turn_objects[bottoms[player] * TURN_OBJECT_WORDS + TO_LIBRARY_RANK] = 0;
            clear_library_interval(
                state.actions->turn_objects + bottoms[player] * TURN_OBJECT_WORDS);
        }
    }
    header[H_PUBLIC_MOVE_INDEX] += consumed;
    for (int index = 0; index < count; ++index) {
        bind_source_abilities(*state.actions, slots[index]);
    }
    header[H_MILLED_FRAME] = effect_frame(state)[FR_INSTANCE];
    header[H_MILLED_PC] = header[H_PC];
    return publish_library_exile_events(state);
}

// The permission outlives its resolving spell and is lost on object departure.
// A slot reused or a physical card re-exiled has a different incarnation.
__device__ bool exile_play_permitted(
    const int *header, const int *objects, int slots, int slot, int incarnation, int player) {
    if (!source_in_zone(objects, slot, incarnation, slots, Z_EXILE)) {
        return false;
    }
    for (int index = 0; index < PLAY_PERMISSIONS; ++index) {
        const int *row = header + PLAY_PERMISSION_HEADER + index * PLAY_PERMISSION_WORDS;
        if (row[PP_SLOT] == slot && row[PP_INCARNATION] == incarnation &&
            row[PP_PLAYER] == player) {
            return true;
        }
    }
    return false;
}

__device__ bool effect_exile_top_play_through_next_turn(const EffectState &state) {
    if (!require_single_library_bank(state.header, effect_frame(state)[FR_CONTROLLER])) {
        return false;
    }
    int *header = state.header;
    const int player = effect_frame(state)[FR_CONTROLLER];
    if (player < 0 || player >= PLAYER_COUNT || header[H_TURN] < 0) {
        fail(header, ERR_UNKNOWN);
        return false;
    }
    LibraryView library;
    if (!inspect_library(
            header, state.objects, state.actions->turn_objects, state.slots, player, library)) {
        return false;
    }
    if (!library.count) {
        return true; // Not a draw: no failed-draw flag or permission.
    }
    int available = -1;
    for (int index = 0; index < PLAY_PERMISSIONS; ++index) {
        const int *row = header + PLAY_PERMISSION_HEADER + index * PLAY_PERMISSION_WORDS;
        if (!row[PP_SLOT] || !source_in_zone(state.objects, row[PP_SLOT], row[PP_INCARNATION],
                                 state.slots, Z_EXILE)) {
            available = index;
            break;
        }
    }
    if (available < 0) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    PublicLibraryMove move;
    int consumed = 0;
    if (!prepare_public_library_moves(state, player, 1, Z_EXILE, &move, consumed)) {
        return false;
    }
    if (!validate_zone_movement(header, state.objects + move.slot * OBJECT_WORDS, Z_EXILE,
            state.actions->source_info)) {
        return false;
    }
    begin_turn_events(header, CONT_RESOLVE_EFFECT);
    move_object(header, state.objects, state.events, move.slot, Z_EXILE, header[H_BOUNDARY_GROUP],
        state.logs, state.tracing, state.actions->source_info);
    if (header[H_MODE] == M_ERROR) {
        return false;
    }
    int *object = state.objects + move.slot * OBJECT_WORDS;
    object[F_DEFINITION] = object[F_PRINTED_DEFINITION] = move.definition;
    object[F_CREATURE] = object[F_PRINTED_CREATURE] = move.creature;
    state.events[E_CREATURE] = move.creature;
    state.events[E_PLAYER] = player;
    state.events[E_TURN_STEP] = header[H_TURN_STEP];
    state.events[E_TURN] = header[H_TURN];
    remove_library_top(state.objects, state.actions->turn_objects, state.slots, player, move.slot);
    header[H_PUBLIC_MOVE_INDEX] += consumed;
    int *row = header + PLAY_PERMISSION_HEADER + available * PLAY_PERMISSION_WORDS;
    row[PP_SLOT] = move.slot;
    row[PP_INCARNATION] = object[F_INCARNATION];
    row[PP_PLAYER] = player;
    row[PP_CREATED_TURN] = header[H_TURN];
    bind_source_abilities(*state.actions, move.slot);
    if (header[H_MODE] != M_ERROR) {
        header[H_MODE] = M_MATCH;
    }
    return header[H_MODE] != M_ERROR;
}

// CR608.2g: the exact exiled lifetime may be cast only while this frame resolves.
// CHOICE storage owns that continuation; no duration permission is created.
__device__ bool effect_exile_top_optional_cast(const EffectState &state) {
    if (!require_single_library_bank(state.header, effect_frame(state)[FR_CONTROLLER])) {
        return false;
    }
    int *header = state.header;
    const int *frame = effect_frame(state);
    if (header[H_CHOICE_KIND]) {
        if (header[H_CHOICE_KIND] != CHOICE_KIND_RESOLUTION_CAST ||
            header[H_CHOICE_FRAME] != frame[FR_INSTANCE] ||
            header[H_CHOICE_PLAYER] != frame[FR_CONTROLLER]) {
            fail(header, ERR_STALE);
            return false;
        }
        if (header[H_CHOICE_ANSWER] < 0) {
            header[H_MODE] = M_OBJECT_CHOICE;
            return false;
        }
        header[H_VALUE] = header[H_CHOICE_ANSWER];
        finish_resolution_choice(header);
        return true;
    }
    int player = frame[FR_CONTROLLER];
    LibraryView library;
    if (!inspect_library(
            header, state.objects, state.actions->turn_objects, state.slots, player, library)) {
        return false;
    }
    if (!library.count) {
        header[H_VALUE] = 0;
        return true;
    }
    PublicLibraryMove move;
    int consumed = 0;
    if (!prepare_public_library_moves(state, player, 1, Z_EXILE, &move, consumed) ||
        !validate_zone_movement(header, state.objects + move.slot * OBJECT_WORDS, Z_EXILE,
            state.actions->source_info)) {
        return false;
    }
    // Reserve the request before the movement. The operation resumes after its
    // events have matched, then exposes a choice owned by the same live frame.
    if (!begin_resolution_choice(*state.actions, CHOICE_KIND_RESOLUTION_CAST, player,
            frame[FR_INSTANCE], move.slot,
            state.objects[move.slot * OBJECT_WORDS + F_INCARNATION] + 1)) {
        return false;
    }
    begin_turn_events(header, CONT_RESOLVE_EFFECT);
    move_object(header, state.objects, state.events, move.slot, Z_EXILE, header[H_BOUNDARY_GROUP],
        state.logs, state.tracing, state.actions->source_info);
    if (header[H_MODE] == M_ERROR) {
        return false;
    }
    int *object = state.objects + move.slot * OBJECT_WORDS;
    object[F_DEFINITION] = object[F_PRINTED_DEFINITION] = move.definition;
    object[F_CREATURE] = object[F_PRINTED_CREATURE] = move.creature;
    state.events[E_CREATURE] = move.creature;
    state.events[E_PLAYER] = player;
    state.events[E_TURN_STEP] = header[H_TURN_STEP];
    state.events[E_TURN] = header[H_TURN];
    remove_library_top(state.objects, state.actions->turn_objects, state.slots, player, move.slot);
    header[H_PUBLIC_MOVE_INDEX] += consumed;
    bind_source_abilities(*state.actions, move.slot);
    const int *definition = card_definition(*state.actions, move.definition);
    if (definition && definition[CARD_KIND] == CARD_KIND_LAND) {
        header[H_CHOICE_ANSWER] = 0;
    }
    if (header[H_MODE] != M_ERROR) {
        header[H_MODE] = M_MATCH;
    }
    return false;
}
