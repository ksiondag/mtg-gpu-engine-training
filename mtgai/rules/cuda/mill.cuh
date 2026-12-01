// CR 701.17: mill as many as possible, together, without a draw occurrence.
// Public move facts are reconstruction input, never a player-selectable choice.
__device__ bool prepare_public_library_moves(const EffectState &state, int player, int count,
    int destination, PublicLibraryMove *plan, int &consumed) {
    if (count && !require_single_library_bank(state.header, player)) {
        return false;
    }
    int *header = state.header;
    consumed = 0;
    int subscriptions_needed = 0, facts_needed = 0;
    for (int index = 0; index < count; ++index) {
        int slot = 0;
        for (int candidate = 1; candidate < state.slots; ++candidate) {
            const int *obj = state.objects + candidate * OBJECT_WORDS;
            if (obj[F_ZONE] == Z_LIBRARY && obj[F_OWNER] == player &&
                state.actions->turn_objects[candidate * TURN_OBJECT_WORDS + TO_LIBRARY_RANK] ==
                    index) {
                slot = candidate;
            }
        }
        int definition = slot ? state.objects[slot * OBJECT_WORDS + F_DEFINITION] : -1;
        int creature = slot ? state.objects[slot * OBJECT_WORDS + F_CREATURE] : -1;
        if (header[H_PUBLIC_MOVE_INDEX] + consumed < header[H_PUBLIC_MOVE_COUNT]) {
            const int *fact = state.actions->public_move_observations +
                              (header[H_PUBLIC_MOVE_INDEX] + consumed) * PUBLIC_MOVE_WORDS;
            int observed = fact[PM_SLOT];
            if (fact[PM_PLAYER] != player || fact[PM_FROM_ZONE] != Z_LIBRARY ||
                !source_in_zone(
                    state.objects, observed, fact[PM_INCARNATION], state.slots, Z_LIBRARY) ||
                fact[PM_TO_ZONE] != zone_movement_destination(header,
                                        state.objects + observed * OBJECT_WORDS, destination,
                                        state.actions->source_info) ||
                state.objects[observed * OBJECT_WORDS + F_OWNER] != player ||
                (slot && observed != slot)) {
                fail(header, ERR_STALE);
                return false;
            }
            int known = state.objects[observed * OBJECT_WORDS + F_DEFINITION];
            int known_creature = state.objects[observed * OBJECT_WORDS + F_CREATURE];
            if ((!library_position_allowed(
                    state.actions->turn_objects + observed * TURN_OBJECT_WORDS, index,
                    state.slots)) ||
                fact[PM_DEFINITION] <= 0 || fact[PM_CREATURE] < 0 || fact[PM_CREATURE] > 1 ||
                (known > 0 && known != fact[PM_DEFINITION]) ||
                (known_creature >= 0 && known_creature != fact[PM_CREATURE])) {
                fail(header, ERR_COMMAND);
                return false;
            }
            slot = observed;
            definition = fact[PM_DEFINITION];
            creature = fact[PM_CREATURE];
            ++consumed;
        } else if (!slot || definition <= 0 || creature < 0) {
            header[H_MODE] = M_PUBLIC_MOVE_OBSERVATION;
            return false; // Publish neither identity nor partial movement while waiting.
        }
        const int *object = state.objects + slot * OBJECT_WORDS;
        if (object[F_INCARNATION] <= 0 || object[F_INCARNATION] == 2147483647) {
            fail(header, ERR_CAPACITY);
            return false;
        }
        for (int earlier = 0; earlier < index; ++earlier) {
            if (plan[earlier].slot == slot) {
                fail(header, ERR_COMMAND);
                return false;
            }
        }
        plan[index] = {slot, definition, creature};
        subscriptions_needed += required_subscriptions(*state.actions, slot, definition);
        facts_needed += required_departure_facts(*state.actions->source_info, slot);
    }
    int selected[LIBRARY_SHUFFLE_CAPACITY];
    if (count > LIBRARY_SHUFFLE_CAPACITY) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    for (int index = 0; index < count; ++index) {
        selected[index] = plan[index].slot;
    }
    if (!preflight_library_graveyard_history(*state.actions, selected, count, destination) ||
        !preflight_library_positions(*state.actions, player, selected, 0, count)) {
        return false;
    }
    if (subscriptions_needed > SUBSCRIPTIONS - header[H_SUBSCRIPTION_COUNT]) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    return preflight_source_fact_space(*state.actions->source_info, facts_needed);
}

__device__ bool effect_mill_controller(const EffectState &state, int amount, int retain) {
    int *header = state.header;
    const int player = effect_frame(state)[FR_CONTROLLER];
    if (amount < 0 || player < 0 || player >= PLAYER_COUNT || (retain != 0 && retain != 1)) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    if (amount && !require_single_library_bank(header, player)) {
        return false;
    }
    // H_VALUE is the full-request predicate, never helper success or stale input.
    // Waiting/error paths cannot publish a successful completion.
    header[H_VALUE] = 0;
    LibraryView library;
    if (!inspect_library(
            header, state.objects, state.actions->turn_objects, state.slots, player, library)) {
        return false;
    }
    int count = amount < library.count ? amount : library.count;
    if (count > EVENTS) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    if (!count) {
        if (retain) {
            for (int slot = 0; slot < state.slots; ++slot) {
                state.actions->choice_options[slot] = 0;
            }
            header[H_MILLED_FRAME] = effect_frame(state)[FR_INSTANCE];
            header[H_MILLED_PC] = header[H_PC] + 1;
        }
        header[H_VALUE] = amount == 0;
        return true; // Empty-library milling never sets failed_draw.
    }
    PublicLibraryMove plan[EVENTS];
    int consumed = 0;
    if (!prepare_public_library_moves(state, player, count, Z_GRAVEYARD, plan, consumed)) {
        return false;
    }
    // Capture every required old-world fact before changing any member.
    for (int index = 0; index < count; ++index) {
        if (!retain_departing_source(*state.actions->source_info, plan[index].slot)) {
            return false;
        }
    }
    if (retain) {
        for (int slot = 0; slot < state.slots; ++slot) {
            state.actions->choice_options[slot] = 0;
        }
        header[H_MILLED_FRAME] = effect_frame(state)[FR_INSTANCE];
        header[H_MILLED_PC] = header[H_PC] + 1;
    }
    begin_turn_events(header, CONT_RESOLVE_EFFECT);
    for (int index = 0; index < count; ++index) {
        int *event = state.events + index * EVENT_WORDS;
        capture_zone_movement(header, event, state.objects + plan[index].slot * OBJECT_WORDS,
            plan[index].slot, Z_GRAVEYARD, header[H_BOUNDARY_GROUP], state.actions->source_info);
        event[E_CREATURE] = plan[index].creature;
        event[E_PLAYER] = player;
        event[E_TURN_STEP] = header[H_TURN_STEP];
        event[E_TURN] = header[H_TURN];
    }
    // Each staged member came from an original rank in [0,count). No ordering
    // is invented for remaining opaque slots; shift only represented ranks.
    for (int slot = 1; slot < state.slots; ++slot) {
        const int *obj = state.objects + slot * OBJECT_WORDS;
        int *rank = state.actions->turn_objects + slot * TURN_OBJECT_WORDS + TO_LIBRARY_RANK;
        if (obj[F_ZONE] == Z_LIBRARY && obj[F_OWNER] == player) {
            int *position = state.actions->turn_objects + slot * TURN_OBJECT_WORDS;
            if (*rank >= count) {
                *rank -= count;
            } else if (position[TO_LIBRARY_LOWER_PLUS_ONE]) {
                int lower = position[TO_LIBRARY_LOWER_PLUS_ONE] - 1;
                int upper = position[TO_LIBRARY_UPPER_PLUS_ONE] - 1;
                set_library_interval(position, lower > count ? lower - count : 0,
                    upper >= count ? upper - count : 0);
            }
        }
    }
    for (int index = 0; index < count; ++index) {
        const PublicLibraryMove &move = plan[index];
        commit_zone_movement(
            header, state.objects, state.events + index * EVENT_WORDS, state.logs, state.tracing);
        int *obj = state.objects + move.slot * OBJECT_WORDS;
        obj[F_DEFINITION] = obj[F_PRINTED_DEFINITION] = move.definition;
        obj[F_CREATURE] = obj[F_PRINTED_CREATURE] = move.creature;
        state.actions->turn_objects[move.slot * TURN_OBJECT_WORDS + TO_LIBRARY_RANK] = -1;
        clear_library_interval(state.actions->turn_objects + move.slot * TURN_OBJECT_WORDS);
        if (retain && (obj[F_ZONE] == Z_GRAVEYARD || obj[F_ZONE] == Z_EXILE ||
                          obj[F_ZONE] == Z_BATTLEFIELD)) {
            state.actions->choice_options[move.slot] = obj[F_INCARNATION];
        }
    }
    // CR 603.12: a short mandatory mill is partial performance, not mill N.
    // Destination replacements remain mill results (CR 701.17c).
    header[H_VALUE] = count == amount;
    header[H_PUBLIC_MOVE_INDEX] += consumed;
    header[H_EVENT_COUNT] = count;
    // Newly disclosed graveyard abilities join only after the whole move commits.
    for (int index = 0; index < count; ++index) {
        bind_source_abilities(*state.actions, plan[index].slot);
    }
    if (header[H_MODE] != M_ERROR) {
        header[H_MODE] = M_MATCH;
    }
    return header[H_MODE] != M_ERROR;
}
