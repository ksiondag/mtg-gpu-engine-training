__device__ const int *library_search_definition(const ActionState &state, int definition);

// CR701.16/608.2c: public reveal is neither a search nor a policy choice.
// This purpose exclusively owns LOOK_STATE until entry and random-bottom finish:
// AMOUNT = revealed prefix length, READY = final hit, TOP/INCARNATION = last
// revealed lifetime, GRAVEYARD_MASK = starting fully specified order. Other look
// purposes retain their original field meanings and cannot consume this state.
__device__ void effect_reveal_until_permanent_random_bottom(const EffectState &state) {
    int *header = state.header, *look = state.actions->look_state;
    const int *frame = effect_frame(state);
    int player = frame[FR_CONTROLLER];
    if (player < 0 || player >= PLAYER_COUNT) {
        fail(header, ERR_UNKNOWN);
        return;
    }
    if (!require_single_library_bank(header, player)) {
        return;
    }
    LibraryView library;
    if (!inspect_library(
            header, state.objects, state.actions->turn_objects, state.slots, player, library)) {
        return;
    }
    if (!look[LS_ACTIVE]) {
        for (int word = 0; word < LOOK_STATE_WORDS; ++word) {
            look[word] = 0;
        }
        look[LS_ACTIVE] = 1;
        look[LS_INSTANCE] = frame[FR_INSTANCE];
        look[LS_PLAYER] = player;
        look[LS_KIND] = LOOK_REVEAL_UNTIL;
        look[LS_LIBRARY_COUNT] = library.count;
        look[LS_GRAVEYARD_MASK] = 1;
        for (int slot = 1; slot < state.slots; ++slot) {
            const int *object = state.objects + slot * OBJECT_WORDS;
            if (object[F_ZONE] == Z_LIBRARY && object[F_OWNER] == player &&
                state.actions->turn_objects[slot * TURN_OBJECT_WORDS + TO_LIBRARY_RANK] < 0) {
                look[LS_GRAVEYARD_MASK] = 0;
            }
        }
    }
    if (look[LS_KIND] != LOOK_REVEAL_UNTIL || look[LS_INSTANCE] != frame[FR_INSTANCE] ||
        look[LS_PLAYER] != player || library.count != look[LS_LIBRARY_COUNT] ||
        look[LS_AMOUNT] < 0 || look[LS_AMOUNT] > library.count) {
        fail(header, ERR_STALE);
        return;
    }
    if (!look[LS_READY] && look[LS_AMOUNT] < library.count) {
        int rank = look[LS_AMOUNT], selected = 0;
        for (int slot = 1; slot < state.slots; ++slot) {
            const int *object = state.objects + slot * OBJECT_WORDS;
            if (object[F_ZONE] == Z_LIBRARY && object[F_OWNER] == player &&
                state.actions->turn_objects[slot * TURN_OBJECT_WORDS + TO_LIBRARY_RANK] == rank) {
                selected = slot;
            }
        }
        int definition = selected ? state.objects[selected * OBJECT_WORDS + F_DEFINITION] : -1;
        int creature = selected ? state.objects[selected * OBJECT_WORDS + F_CREATURE] : -1;
        bool consume = header[H_LOOK_OBSERVATION_INDEX] < header[H_LOOK_OBSERVATION_COUNT];
        if (consume) {
            const int *fact = state.actions->look_observations +
                              header[H_LOOK_OBSERVATION_INDEX] * LOOK_OBSERVATION_WORDS;
            int slot = fact[LOBS_SLOT];
            if (fact[LOBS_PLAYER] != player || fact[LOBS_PUBLIC_DISCLOSURE] != 1 ||
                !source_in_zone(
                    state.objects, slot, fact[LOBS_INCARNATION], state.slots, Z_LIBRARY) ||
                state.objects[slot * OBJECT_WORDS + F_OWNER] != player ||
                (selected && selected != slot)) {
                fail(header, ERR_STALE);
                return;
            }
            const int *object = state.objects + slot * OBJECT_WORDS;
            if ((!library_position_allowed(
                    state.actions->turn_objects + slot * TURN_OBJECT_WORDS, rank, library.count)) ||
                fact[LOBS_DEFINITION] <= 0 ||
                (object[F_DEFINITION] > 0 && object[F_DEFINITION] != fact[LOBS_DEFINITION]) ||
                (object[F_CREATURE] >= 0 && object[F_CREATURE] != fact[LOBS_CREATURE])) {
                fail(header, ERR_COMMAND);
                return;
            }
            selected = slot;
            definition = fact[LOBS_DEFINITION];
            creature = fact[LOBS_CREATURE];
        } else if (!selected || definition <= 0 || creature < 0) {
            header[H_MODE] = M_LOOK_OBSERVATION;
            return;
        }
        const int *printing = library_search_definition(*state.actions, definition);
        const int *object = state.objects + selected * OBJECT_WORDS;
        if (!printing || creature != !!(printing[SEARCH_DEF_TYPES] & TYPE_CREATURE) ||
            object[F_TOKEN] != 0 || object[F_SPELL_COPY] != 0) {
            fail(header, ERR_UNKNOWN);
            return;
        }
        if (!preflight_library_positions(*state.actions, player, &selected, rank, 1)) {
            return;
        }
        if (required_subscriptions(*state.actions, selected, definition) >
            SUBSCRIPTIONS - header[H_SUBSCRIPTION_COUNT]) {
            fail(header, ERR_CAPACITY);
            return;
        }
        // Reveal changes public knowledge, never the zone or incarnation.
        state.objects[selected * OBJECT_WORDS + F_DEFINITION] = definition;
        state.objects[selected * OBJECT_WORDS + F_PRINTED_DEFINITION] = definition;
        state.objects[selected * OBJECT_WORDS + F_CREATURE] = creature;
        state.objects[selected * OBJECT_WORDS + F_PRINTED_CREATURE] = creature;
        state.actions->turn_objects[selected * TURN_OBJECT_WORDS + TO_LIBRARY_RANK] = rank;
        clear_library_interval(state.actions->turn_objects + selected * TURN_OBJECT_WORDS);
        bind_source_abilities(*state.actions, selected);
        look[LS_TOP] = selected;
        look[LS_INCARNATION] = object[F_INCARNATION];
        look[LS_DEFINITION] = definition;
        look[LS_CREATURE] = creature;
        look[LS_READY] = !!(printing[SEARCH_DEF_TYPES] & (TYPE_CREATURE | TYPE_PLANESWALKER));
        ++look[LS_AMOUNT];
        if (consume) {
            ++header[H_LOOK_OBSERVATION_INDEX];
        }
        begin_turn_events(header, CONT_RESOLVE_EFFECT);
        turn_event(
            header, state.events, EV_CARD_REVEALED, selected, object[F_INCARNATION], player, 0);
        trace(header, state.logs, T_REVEAL, selected, object[F_INCARNATION], frame[FR_INSTANCE],
            definition, player, header[H_BOUNDARY_GROUP], state.tracing);
        header[H_MODE] = M_MATCH;
        return;
    }
    int hit = look[LS_READY] ? look[LS_TOP] : 0;
    int count = look[LS_AMOUNT] - !!hit;
    if (count > LIBRARY_SHUFFLE_CAPACITY) {
        fail(header, ERR_CAPACITY);
        return;
    }
    EntryReservations reservations = {};
    PreparedPermanentEntry entry;
    if (hit && (!source_in_zone(state.objects, hit, look[LS_INCARNATION], state.slots, Z_LIBRARY) ||
                   !prepare_ordinary_entry(*state.actions, hit, player, reservations, entry) ||
                   !validate_entry_reservations(*state.actions, reservations))) {
        if (header[H_MODE] != M_ERROR && header[H_MODE] != M_OBJECT_CHOICE) {
            fail(header, ERR_STALE);
        }
        return;
    }
    int order[LIBRARY_SHUFFLE_CAPACITY], filled = 0;
    for (int slot = 1; slot < state.slots; ++slot) {
        const int *object = state.objects + slot * OBJECT_WORDS;
        int rank = state.actions->turn_objects[slot * TURN_OBJECT_WORDS + TO_LIBRARY_RANK];
        if (object[F_ZONE] == Z_LIBRARY && object[F_OWNER] == player && rank >= 0 && rank < count) {
            order[filled++] = slot;
        }
    }
    if (filled != count) {
        fail(header, ERR_UNKNOWN);
        return;
    }
    unsigned int random = (unsigned int)header[H_SHUFFLE_RNG];
    if (look[LS_GRAVEYARD_MASK]) {
        for (int index = count - 1; index > 0; --index) {
            int other = 0;
            if (!shuffle_below(random, index + 1, other)) {
                fail(header, ERR_CAPACITY);
                return;
            }
            int temporary = order[index];
            order[index] = order[other];
            order[other] = temporary;
        }
    } else if (count > 1) {
        shuffle_random(random);
    }
    // Every preflight precedes entry/randomization. The original unexamined
    // suffix retains relative order; only the revealed nonhit segment moves.
    begin_turn_events(header, CONT_RESOLVE_EFFECT);
    if (hit) {
        commit_ordinary_entry(*state.actions, entry, header[H_BOUNDARY_GROUP], frame[FR_INSTANCE]);
        if (header[H_MODE] == M_ERROR) {
            return;
        }
    }
    int bottom = library.count - look[LS_AMOUNT];
    for (int slot = 1; slot < state.slots; ++slot) {
        int *position = state.actions->turn_objects + slot * TURN_OBJECT_WORDS;
        const int *object = state.objects + slot * OBJECT_WORDS;
        if (object[F_ZONE] != Z_LIBRARY || object[F_OWNER] != player) {
            continue;
        }
        bool revealed = false;
        for (int index = 0; index < count; ++index) {
            revealed |= order[index] == slot;
        }
        if (revealed) {
            continue;
        }
        int lower = library_lower(position), upper = library_upper(position, library.count);
        lower = lower > look[LS_AMOUNT] ? lower - look[LS_AMOUNT] : 0;
        upper -= look[LS_AMOUNT];
        if (upper >= bottom) {
            upper = bottom - 1;
        }
        set_library_interval(position, lower, upper);
    }
    for (int index = 0; index < count; ++index) {
        int *position = state.actions->turn_objects + order[index] * TURN_OBJECT_WORDS;
        if (count == 1 || look[LS_GRAVEYARD_MASK]) {
            position[TO_LIBRARY_RANK] = bottom + index;
            clear_library_interval(position);
        } else {
            set_library_interval(position, bottom, bottom + count - 1);
        }
    }
    if (hit) {
        int *position = state.actions->turn_objects + hit * TURN_OBJECT_WORDS;
        position[TO_LIBRARY_RANK] = -1;
        clear_library_interval(position);
    }
    header[H_SHUFFLE_RNG] = (int)random;
    look[LS_ACTIVE] = 0;
    ++header[H_PC];
    header[H_MODE] = header[H_EVENT_COUNT] ? M_MATCH : M_RESOLVE;
}
