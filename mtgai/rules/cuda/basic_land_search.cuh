// Typed library searches share reveal/hand/shuffle; typecycling remains CR702.29e.
// Observations supply contemporary private faces; the GPU derives all eligibility.
__device__ const int *library_search_definition(const ActionState &state, int definition) {
    int low = 0, high = state.search_definition_count;
    while (low < high) {
        int middle = low + (high - low) / 2;
        const int *row = state.search_definitions + middle * SEARCH_DEFINITION_WORDS;
        if (row[SEARCH_DEF_DEFINITION] < definition) {
            low = middle + 1;
        } else {
            high = middle;
        }
    }
    const int *row = low < state.search_definition_count
                         ? state.search_definitions + low * SEARCH_DEFINITION_WORDS
                         : nullptr;
    return row && row[SEARCH_DEF_DEFINITION] == definition ? row : nullptr;
}

__device__ int library_search_quality(const ActionState &state, int definition) {
    const int *row = library_search_definition(state, definition);
    if (state.header[H_CHOICE_KIND] == CHOICE_KIND_PRIVATE_CARD_SEARCH) {
        return definition > 0 && row ? 1 : -1;
    }
    if (!row) {
        return -1;
    }
    if (state.header[H_CHOICE_KIND] == CHOICE_KIND_COLORLESS_CREATURE_SEARCH) {
        if (!(row[SEARCH_DEF_TYPES] & TYPE_CREATURE)) {
            return 0;
        }
        return row[SEARCH_DEF_COLORS] < 0 ? -1 : row[SEARCH_DEF_COLORS] == 0;
    }
    if (state.header[H_CHOICE_KIND] == CHOICE_KIND_CREATURE_TYPE_SEARCH) {
        int identity = state.header[H_CHOICE_FILTER] - CREATURE_TYPE_ID_FIRST;
        if (identity < 0 || identity >= CREATURE_TYPE_ID_COUNT) {
            return -1;
        }
        return !!(row[SEARCH_DEF_TYPES] & TYPE_CREATURE) &&
               !!(row[SEARCH_DEF_CREATURE_TYPES_0 + identity / CREATURE_TYPE_ID_BITS] &
                   (1 << (identity % CREATURE_TYPE_ID_BITS)));
    }
    if (state.header[H_CHOICE_KIND] == CHOICE_KIND_LAND_GRAVEYARD_SEARCH ||
        state.header[H_CHOICE_KIND] == CHOICE_KIND_LAND_BATTLEFIELD_GROUP_SEARCH) {
        return !!(row[SEARCH_DEF_TYPES] & TYPE_LAND);
    }
    if (state.header[H_CHOICE_KIND] == CHOICE_KIND_PLANESWALKER_SEARCH) {
        return !!(row[SEARCH_DEF_TYPES] & TYPE_PLANESWALKER);
    }
    return state.header[H_CHOICE_KIND] == CHOICE_KIND_ENCHANTMENT_SEARCH
               ? !!(row[SEARCH_DEF_TYPES] & TYPE_ENCHANTMENT)
               : row[SEARCH_DEF_BASIC_LAND];
}

__device__ bool apply_search_observations(const ActionState &state, int player) {
    if (!require_single_library_bank(state.header, player)) {
        return false;
    }
    int *header = state.header;
    const bool public_selected = header[H_VIEWER] >= 0 && header[H_VIEWER] != player;
    int start = header[H_SEARCH_OBSERVATION_INDEX], end = start;
    if (start < 0 || header[H_SEARCH_OBSERVATION_COUNT] < start ||
        header[H_SEARCH_OBSERVATION_COUNT] > state.search_observation_capacity ||
        state.search_observation_capacity < 1 ||
        state.search_observation_capacity > SEARCH_OBSERVATIONS) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    while (end < header[H_SEARCH_OBSERVATION_COUNT]) {
        const int *fact = state.search_observations + end * SEARCH_OBSERVATION_WORDS;
        if (fact[SEARCH_OBS_REQUEST] > header[H_CHOICE_REQUEST]) {
            break;
        }
        int slot = fact[SEARCH_OBS_SLOT], definition = fact[SEARCH_OBS_DEFINITION];
        if (fact[SEARCH_OBS_REQUEST] != header[H_CHOICE_REQUEST] ||
            fact[SEARCH_OBS_PLAYER] != player ||
            !source_in_zone(
                state.objects, slot, fact[SEARCH_OBS_INCARNATION], state.slots, Z_LIBRARY) ||
            state.objects[slot * OBJECT_WORDS + F_OWNER] != player) {
            fail(header, ERR_STALE);
            return false;
        }
        // An outside viewer learns only the selected, publicly revealed selected card,
        // after the opaque opponent choice. No other library face is admitted.
        if (public_selected && header[H_CHOICE_KIND] == CHOICE_KIND_PRIVATE_CARD_SEARCH) {
            fail(header, ERR_STALE);
            return false;
        }
        if (public_selected &&
            (library_search_quality(state, definition) != 1 ||
                (header[H_CHOICE_KIND] == CHOICE_KIND_DISTINCT_BASIC_LAND_SEARCH ||
                            header[H_CHOICE_KIND] == CHOICE_KIND_LAND_BATTLEFIELD_GROUP_SEARCH
                        ? state.choice_options[slot] >= 0
                        : header[H_CHOICE_ANSWER] <= 0 || slot != header[H_CHOICE_ANSWER] ||
                              end != start))) {
            fail(header, ERR_STALE);
            return false;
        }
        const int *object = state.objects + slot * OBJECT_WORDS;
        const int *printing = library_search_definition(state, definition);
        if (!printing ||
            fact[SEARCH_OBS_CREATURE] != !!(printing[SEARCH_DEF_TYPES] & TYPE_CREATURE)) {
            fail(header, ERR_STALE);
            return false;
        }
        if (definition <= 0 || library_search_quality(state, definition) < 0 ||
            (fact[SEARCH_OBS_CREATURE] != 0 && fact[SEARCH_OBS_CREATURE] != 1) ||
            (object[F_DEFINITION] > 0 && object[F_DEFINITION] != definition) ||
            (object[F_CREATURE] >= 0 && object[F_CREATURE] != fact[SEARCH_OBS_CREATURE])) {
            fail(header, ERR_UNKNOWN);
            return false;
        }
        for (int previous = start; previous < end; ++previous) {
            if (state.search_observations[previous * SEARCH_OBSERVATION_WORDS + SEARCH_OBS_SLOT] ==
                slot) {
                fail(header, ERR_COMMAND);
                return false;
            }
        }
        ++end;
    }
    // Validate the complete supplied group before publishing any face.
    for (int index = start; index < end; ++index) {
        const int *fact = state.search_observations + index * SEARCH_OBSERVATION_WORDS;
        int *object = state.objects + fact[SEARCH_OBS_SLOT] * OBJECT_WORDS;
        object[F_DEFINITION] = fact[SEARCH_OBS_DEFINITION];
        object[F_CREATURE] = fact[SEARCH_OBS_CREATURE];
    }
    header[H_SEARCH_OBSERVATION_INDEX] = end;
    return true;
}

// A per-game32-bit Weyl sequence with a bijective integer mixer. Rejection
// removes modulo bias. Eight attempts bound pathological work before mutation.
__device__ unsigned int shuffle_random(unsigned int &state) {
    state += 0x9e3779b9u;
    unsigned int value = state;
    value = (value ^ (value >> 16)) * 0x21f0aaadu;
    value = (value ^ (value >> 15)) * 0x735a2d97u;
    return value ^ (value >> 15);
}

__device__ bool shuffle_below(unsigned int &state, unsigned int bound, int &result) {
    unsigned int threshold = (0u - bound) % bound;
    for (int attempt = 0; attempt < 8; ++attempt) {
        unsigned int value = shuffle_random(state);
        if (value >= threshold) {
            result = value % bound;
            return true;
        }
    }
    return false;
}

// A resolution-local staged set reuses the current request's option lifetimes.
// Negative values are selected physical incarnations; no card moves until END/max.
__device__ void apply_distinct_basic_land_choice(const ActionState &state, const int *command) {
    int *header = state.header;
    if (command[C_KIND] != CMD_CHOOSE_OBJECT ||
        !resolution_choice_identity(
            state, command[OBJECT_CHOICE_CMD_PLAYER], command[OBJECT_CHOICE_CMD_REQUEST])) {
        fail(header, ERR_COMMAND);
        return;
    }
    int slot = command[OBJECT_CHOICE_CMD_SLOT];
    if (!slot && !command[OBJECT_CHOICE_CMD_INCARNATION]) {
        header[H_CHOICE_ANSWER] = -2;
    } else {
        bool observed = header[H_VIEWER] >= 0 && header[H_VIEWER] != header[H_CHOICE_PLAYER];
        if (slot <= 0 || slot >= state.slots || state.choice_options[slot] <= 0 ||
            !source_in_zone(state.objects, slot, command[OBJECT_CHOICE_CMD_INCARNATION],
                state.slots, Z_LIBRARY) ||
            command[OBJECT_CHOICE_CMD_INCARNATION] != state.choice_options[slot] ||
            state.objects[slot * OBJECT_WORDS + F_OWNER] != header[H_CHOICE_PLAYER] ||
            header[H_CHOICE_ANSWER] >= header[H_CHOICE_FILTER]) {
            fail(header, ERR_STALE);
            return;
        }
        int quality =
            library_search_quality(state, state.objects[slot * OBJECT_WORDS + F_DEFINITION]);
        if (quality != 1 && !(observed && quality < 0)) {
            fail(header, ERR_COMMAND);
            return;
        }
        const int *face =
            library_search_definition(state, state.objects[slot * OBJECT_WORDS + F_DEFINITION]);
        for (int prior = 1; prior < state.slots; ++prior) {
            if (state.choice_options[prior] >= 0) {
                continue;
            }
            const int *other = library_search_definition(
                state, state.objects[prior * OBJECT_WORDS + F_DEFINITION]);
            if (header[H_CHOICE_KIND] == CHOICE_KIND_DISTINCT_BASIC_LAND_SEARCH && face && other &&
                face[SEARCH_DEF_NAME_KEY] == other[SEARCH_DEF_NAME_KEY]) {
                fail(header, ERR_COMMAND);
                return;
            }
        }
        state.choice_options[slot] = -state.choice_options[slot];
        ++header[H_CHOICE_ANSWER];
    }
    ++header[H_COMMAND];
    header[H_MODE] = M_RESOLVE;
}

__device__ bool effect_search_land_group(const EffectState &state, bool battlefield) {
    if (!require_single_library_bank(state.header, effect_frame(state)[FR_CONTROLLER])) {
        return false;
    }
    const ActionState &actions = *state.actions;
    int *header = state.header;
    const int *frame = effect_frame(state);
    int player = frame[FR_CONTROLLER];
    bool observed = header[H_VIEWER] >= 0 && header[H_VIEWER] != player;
    const int maximum = battlefield ? frame[FR_EVENT_DAMAGE_AMOUNT] - 1 : frame[FR_CHOSEN_X];
    const int kind = battlefield ? CHOICE_KIND_LAND_BATTLEFIELD_GROUP_SEARCH
                                 : CHOICE_KIND_DISTINCT_BASIC_LAND_SEARCH;
    const int destination = battlefield ? Z_BATTLEFIELD : Z_HAND;
    if (maximum < 0) {
        fail(header, ERR_UNKNOWN);
        return false;
    }
    bool initial = !header[H_CHOICE_KIND];
    if (initial) {
        if (!begin_resolution_choice(actions, kind, player, frame[FR_INSTANCE], frame[FR_SOURCE],
                frame[FR_INCARNATION])) {
            return false;
        }
        header[H_CHOICE_FILTER] = maximum;
        header[H_CHOICE_ANSWER] = 0;
        for (int slot = 0; slot < state.slots; ++slot) {
            actions.choice_options[slot] = 0;
        }
    }
    if (header[H_CHOICE_KIND] != kind || header[H_CHOICE_FRAME] != frame[FR_INSTANCE] ||
        header[H_CHOICE_PLAYER] != player || header[H_CHOICE_FILTER] != maximum) {
        fail(header, ERR_STALE);
        return false;
    }
    LibraryView library;
    if (!inspect_library(
            header, state.objects, actions.turn_objects, state.slots, player, library) ||
        !apply_search_observations(actions, player)) {
        return false;
    }
    bool done = header[H_CHOICE_ANSWER] == -2 || header[H_CHOICE_ANSWER] == maximum;
    bool unknown = false;
    int selected = 0;
    for (int slot = 1; slot < state.slots; ++slot) {
        const int *object = state.objects + slot * OBJECT_WORDS;
        if (actions.choice_options[slot] < 0) {
            int lifetime = -actions.choice_options[slot];
            const int *face = library_search_definition(actions, object[F_DEFINITION]);
            if (!source_in_zone(state.objects, slot, lifetime, state.slots, Z_LIBRARY) ||
                object[F_OWNER] != player || object[F_TOKEN] != 0 || object[F_SPELL_COPY] != 0 ||
                (face && library_search_quality(actions, object[F_DEFINITION]) != 1)) {
                fail(header, ERR_STALE);
                return false;
            }
            if (!face) {
                unknown = true;
            }
            for (int prior = 1; prior < slot; ++prior) {
                if (actions.choice_options[prior] >= 0) {
                    continue;
                }
                const int *other = library_search_definition(
                    actions, state.objects[prior * OBJECT_WORDS + F_DEFINITION]);
                if (!battlefield && face && other &&
                    face[SEARCH_DEF_NAME_KEY] == other[SEARCH_DEF_NAME_KEY]) {
                    fail(header, ERR_COMMAND);
                    return false;
                }
            }
            ++selected;
            continue;
        }
        int member = 0;
        if (!done && object[F_ZONE] == Z_LIBRARY && object[F_OWNER] == player &&
            object[F_TOKEN] != 1 && object[F_SPELL_COPY] <= 0) {
            int quality = library_search_quality(actions, object[F_DEFINITION]);
            unknown |=
                !observed && (quality < 0 || object[F_TOKEN] < 0 || object[F_SPELL_COPY] < 0);
            if (quality == 1 || (observed && quality < 0)) {
                member = object[F_INCARNATION];
                const int *face = library_search_definition(actions, object[F_DEFINITION]);
                for (int prior = 1; prior < state.slots; ++prior) {
                    if (actions.choice_options[prior] >= 0) {
                        continue;
                    }
                    const int *other = library_search_definition(
                        actions, state.objects[prior * OBJECT_WORDS + F_DEFINITION]);
                    if (!battlefield && face && other &&
                        face[SEARCH_DEF_NAME_KEY] == other[SEARCH_DEF_NAME_KEY]) {
                        member = 0;
                    }
                }
            }
        }
        actions.choice_options[slot] = member;
    }
    if (unknown || !done) {
        // An outside observer supplies the complete public reveal only after
        // all opaque physical picks. Never demand future faces after pick one.
        header[H_MODE] = unknown && (!observed || done) ? M_SEARCH_OBSERVATION : M_OBJECT_CHOICE;
        return false;
    }
    if (selected > maximum || library.count > LIBRARY_SHUFFLE_CAPACITY ||
        header[H_BOUNDARY_GROUP] == 2147483647 ||
        (battlefield ? selected : selected * 2) + 1 > EVENTS) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    int subscriptions = 0;
    for (int slot = 1; slot < state.slots; ++slot) {
        if (actions.choice_options[slot] >= 0) {
            continue;
        }
        const int *object = state.objects + slot * OBJECT_WORDS;
        if (object[F_INCARNATION] == 2147483647 ||
            !validate_zone_movement(header, object, destination, actions.source_info)) {
            if (header[H_MODE] != M_ERROR) {
                fail(header, ERR_CAPACITY);
            }
            return false;
        }
        subscriptions += required_subscriptions(actions, slot, object[F_DEFINITION]);
    }
    if (subscriptions > SUBSCRIPTIONS - header[H_SUBSCRIPTION_COUNT]) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    // Prepare every entering permanent against the unchanged pre-entry world.
    // The bounded local plans are transient; no pointers enter persistent state.
    PreparedPermanentEntry entries[LIBRARY_SHUFFLE_CAPACITY];
    EntryReservations reservations = {};
    // The service itself emits SEARCH and SHUFFLE in addition to each entry's
    // reserved movement/entry traces. Reserve the whole action before mutation.
    reservations.traces = state.tracing ? 2 : 0;
    if (state.tracing && (battlefield ? reservations.traces : selected * 2 + reservations.traces) >
                             TRACES - header[H_TRACE_COUNT]) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    int entry_count = 0;
    if (battlefield) {
        for (int slot = 1; slot < state.slots; ++slot) {
            if (actions.choice_options[slot] < 0) {
                if (entry_count >= LIBRARY_SHUFFLE_CAPACITY ||
                    !prepare_ordinary_entry(
                        actions, slot, player, reservations, entries[entry_count], nullptr, 0, 1)) {
                    if (header[H_MODE] != M_ERROR) {
                        fail(header, ERR_CAPACITY);
                    }
                    return false;
                }
                ++entry_count;
            }
        }
        // Leave space for the single shuffle occurrence too.
        if (reservations.events + 1 > EVENTS ||
            !validate_entry_reservations(actions, reservations)) {
            if (header[H_MODE] != M_ERROR) {
                fail(header, ERR_CAPACITY);
            }
            return false;
        }
    }
    int order[LIBRARY_SHUFFLE_CAPACITY];
    int count = 0;
    bool ordered = true;
    for (int slot = 1; slot < state.slots; ++slot) {
        const int *object = state.objects + slot * OBJECT_WORDS;
        if (object[F_ZONE] == Z_LIBRARY && object[F_OWNER] == player) {
            ordered &= actions.turn_objects[slot * TURN_OBJECT_WORDS + TO_LIBRARY_RANK] >= 0;
            if (actions.choice_options[slot] >= 0) {
                order[count++] = slot;
            }
        }
    }
    unsigned int random = (unsigned int)header[H_SHUFFLE_RNG];
    if (ordered) {
        for (int index = count - 1; index > 0; --index) {
            int other;
            if (!shuffle_below(random, index + 1, other)) {
                fail(header, ERR_CAPACITY);
                return false;
            }
            int temporary = order[index];
            order[index] = order[other];
            order[other] = temporary;
        }
    }
    // Even a zero/one-card library produces a genuine shuffle occurrence.
    shuffle_random(random);
    ++header[H_BOUNDARY_GROUP];
    begin_turn_events(header, CONT_RESOLVE_EFFECT);
    trace(header, state.logs, T_SEARCH_BASIC_LAND, frame[FR_SOURCE], frame[FR_INCARNATION],
        frame[FR_INSTANCE], selected, player, header[H_BOUNDARY_GROUP], state.tracing);
    // Hand searches reveal first. Battlefield searches have no extra reveal event.
    for (int slot = 1; slot < state.slots; ++slot) {
        if (!battlefield && actions.choice_options[slot] < 0) {
            const int *object = state.objects + slot * OBJECT_WORDS;
            turn_event(
                header, state.events, EV_CARD_REVEALED, slot, object[F_INCARNATION], player, 0);
            trace(header, state.logs, T_REVEAL, slot, object[F_INCARNATION], frame[FR_INSTANCE],
                object[F_DEFINITION], player, header[H_BOUNDARY_GROUP], state.tracing);
        }
    }
    int entry_index = 0;
    for (int slot = 1; slot < state.slots; ++slot) {
        if (actions.choice_options[slot] < 0) {
            int definition = state.objects[slot * OBJECT_WORDS + F_DEFINITION];
            int creature = state.objects[slot * OBJECT_WORDS + F_CREATURE];
            if (battlefield) {
                commit_ordinary_entry(
                    actions, entries[entry_index++], header[H_BOUNDARY_GROUP], frame[FR_INSTANCE]);
            } else {
                move_object(header, state.objects, state.events, slot, Z_HAND,
                    header[H_BOUNDARY_GROUP], state.logs, state.tracing, actions.source_info);
            }
            if (header[H_MODE] == M_ERROR) {
                return false;
            }
            int *object = state.objects + slot * OBJECT_WORDS;
            object[F_DEFINITION] = object[F_PRINTED_DEFINITION] = definition;
            object[F_CREATURE] = object[F_PRINTED_CREATURE] = creature;
            actions.turn_objects[slot * TURN_OBJECT_WORDS + TO_LIBRARY_RANK] = -1;
            bind_source_abilities(actions, slot);
        }
    }
    if (battlefield && !finish_permanent_entry_group(actions, state.effects)) {
        return false;
    }
    for (int index = 0; index < count; ++index) {
        clear_library_interval(actions.turn_objects + order[index] * TURN_OBJECT_WORDS);
        actions.turn_objects[order[index] * TURN_OBJECT_WORDS + TO_LIBRARY_RANK] =
            ordered ? index : -1;
    }
    header[H_SHUFFLE_RNG] = (int)random;
    turn_event(header, state.events, EV_LIBRARY_SHUFFLED, 0, 0, player, -1);
    state.events[(header[H_EVENT_COUNT] - 1) * EVENT_WORDS + E_AMOUNT] = count;
    trace(header, state.logs, T_SHUFFLE, 0, 0, frame[FR_INSTANCE], count, ordered,
        header[H_BOUNDARY_GROUP], state.tracing);
    if (header[H_MODE] == M_ERROR) {
        return false;
    }
    finish_resolution_choice(header);
    ++header[H_PC];
    header[H_MODE] = M_MATCH;
    return false;
}

__device__ void apply_basic_land_search_choice(const ActionState &state, const int *command) {
    int *header = state.header;
    if (command[C_KIND] != CMD_CHOOSE_OBJECT ||
        !resolution_choice_identity(
            state, command[OBJECT_CHOICE_CMD_PLAYER], command[OBJECT_CHOICE_CMD_REQUEST])) {
        fail(header, ERR_COMMAND);
        return;
    }
    if (header[H_CHOICE_KIND] == CHOICE_KIND_DISTINCT_BASIC_LAND_SEARCH ||
        header[H_CHOICE_KIND] == CHOICE_KIND_LAND_BATTLEFIELD_GROUP_SEARCH) {
        apply_distinct_basic_land_choice(state, command);
        return;
    }
    int slot = command[OBJECT_CHOICE_CMD_SLOT];
    const int quality =
        slot > 0 && slot < state.slots
            ? library_search_quality(state, state.objects[slot * OBJECT_WORDS + F_DEFINITION])
            : 0;
    const bool observed_opponent =
        header[H_VIEWER] >= 0 && header[H_VIEWER] != header[H_CHOICE_PLAYER];
    bool mandatory = header[H_CHOICE_KIND] == CHOICE_KIND_PRIVATE_CARD_SEARCH;
    if (slot == 0 ? mandatory || command[OBJECT_CHOICE_CMD_INCARNATION] != 0
                  : slot <= 0 || slot >= state.slots || !state.choice_options[slot] ||
                        command[OBJECT_CHOICE_CMD_INCARNATION] != state.choice_options[slot] ||
                        !source_in_zone(state.objects, slot, state.choice_options[slot],
                            state.slots, Z_LIBRARY) ||
                        state.objects[slot * OBJECT_WORDS + F_OWNER] != header[H_CHOICE_PLAYER] ||
                        state.objects[slot * OBJECT_WORDS + F_TOKEN] != 0 ||
                        state.objects[slot * OBJECT_WORDS + F_SPELL_COPY] != 0 ||
                        (quality != 1 && !(observed_opponent && quality < 0))) {
        fail(header, ERR_STALE);
        return;
    }
    header[H_CHOICE_ANSWER] = slot;
    ++header[H_COMMAND];
    header[H_MODE] = M_RESOLVE;
}

__device__ bool effect_search_basic_land(const EffectState &state, int types, int destination) {
    if (!require_single_library_bank(state.header, effect_frame(state)[FR_CONTROLLER])) {
        return false;
    }
    if (types == LIBRARY_SEARCH_DISTINCT_BASIC_NAMES_X && destination == Z_HAND) {
        return effect_search_land_group(state, false);
    }
    if (types == LIBRARY_SEARCH_LANDS_EVENT_DAMAGE && destination == Z_BATTLEFIELD) {
        return effect_search_land_group(state, true);
    }
    const ActionState &actions = *state.actions;
    int *header = state.header;
    const int *frame = effect_frame(state);
    int player = frame[FR_CONTROLLER];
    const bool observed_opponent = header[H_VIEWER] >= 0 && header[H_VIEWER] != player;
    const bool private_search = types == 0 && destination == Z_HAND;
    const bool colorless_creature =
        types == LIBRARY_SEARCH_COLORLESS_CREATURE && destination == Z_HAND;
    const bool selected_top = types == TYPE_PLANESWALKER && destination == Z_LIBRARY;
    const bool planeswalker_entry = types == TYPE_PLANESWALKER && destination == Z_BATTLEFIELD;
    // Negative canonical identity selects a creature AND that creature type.
    const bool creature_search = types <= -CREATURE_TYPE_ID_FIRST &&
                                 types > -(CREATURE_TYPE_ID_FIRST + CREATURE_TYPE_ID_COUNT) &&
                                 destination == Z_BATTLEFIELD;
    if (!private_search && !creature_search && !selected_top && !planeswalker_entry &&
        !colorless_creature && !(types == 0 && destination == Z_BATTLEFIELD) &&
        !((types == 0 || types == TYPE_ENCHANTMENT) && destination == 0) &&
        !(types == TYPE_LAND && destination == Z_GRAVEYARD)) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    const int kind = colorless_creature                   ? CHOICE_KIND_COLORLESS_CREATURE_SEARCH
                     : selected_top || planeswalker_entry ? CHOICE_KIND_PLANESWALKER_SEARCH
                     : creature_search                    ? CHOICE_KIND_CREATURE_TYPE_SEARCH
                     : private_search                     ? CHOICE_KIND_PRIVATE_CARD_SEARCH
                     : types == TYPE_LAND                 ? CHOICE_KIND_LAND_GRAVEYARD_SEARCH
                     : types == TYPE_ENCHANTMENT          ? CHOICE_KIND_ENCHANTMENT_SEARCH
                                                          : CHOICE_KIND_BASIC_LAND_SEARCH;
    const int target_zone = destination ? destination : Z_HAND;
    if (!header[H_CHOICE_KIND]) {
        if (!begin_resolution_choice(actions, kind, player, frame[FR_INSTANCE], frame[FR_SOURCE],
                frame[FR_INCARNATION])) {
            return false;
        }
    }
    if (header[H_CHOICE_KIND] != kind || header[H_CHOICE_FRAME] != frame[FR_INSTANCE] ||
        header[H_CHOICE_PLAYER] != player || header[H_CHOICE_SUBJECT] != frame[FR_SOURCE] ||
        header[H_CHOICE_SUBJECT_INCARNATION] != frame[FR_INCARNATION]) {
        fail(header, ERR_STALE);
        return false;
    }
    if (creature_search) {
        header[H_CHOICE_FILTER] = -types;
    }
    LibraryView library;
    if (!inspect_library(
            header, state.objects, actions.turn_objects, state.slots, player, library)) {
        return false;
    }
    if (header[H_CHOICE_ANSWER] < 0) {
        if (!apply_search_observations(actions, player)) {
            return false;
        }
        bool unknown = false;
        for (int slot = 1; slot < state.slots; ++slot) {
            const int *object = state.objects + slot * OBJECT_WORDS;
            int member = 0;
            if (object[F_ZONE] == Z_LIBRARY && object[F_OWNER] == player) {
                int quality = library_search_quality(actions, object[F_DEFINITION]);
                if (object[F_TOKEN] == 1 || object[F_SPELL_COPY] > 0) {
                    actions.choice_options[slot] = 0;
                    continue;
                }
                unknown |= (quality < 0 || object[F_TOKEN] < 0 || object[F_SPELL_COPY] < 0) &&
                           !observed_opponent;
                member =
                    quality == 1 || (observed_opponent && quality < 0) ? object[F_INCARNATION] : 0;
            }
            actions.choice_options[slot] = member;
        }
        if (private_search && library.count == 0) {
            header[H_CHOICE_ANSWER] = 0;
        } else {
            header[H_MODE] = unknown ? M_SEARCH_OBSERVATION : M_OBJECT_CHOICE;
            return false;
        }
    }
    int selected = header[H_CHOICE_ANSWER];
    if (observed_opponent && !private_search) {
        if (!apply_search_observations(actions, player)) {
            return false;
        }
        if (selected > 0 && selected < state.slots &&
            library_search_quality(actions, state.objects[selected * OBJECT_WORDS + F_DEFINITION]) <
                0) {
            header[H_MODE] = M_SEARCH_OBSERVATION;
            return false;
        }
    }
    if (selected && (selected <= 0 || selected >= state.slots ||
                        !source_in_zone(state.objects, selected, actions.choice_options[selected],
                            state.slots, Z_LIBRARY) ||
                        state.objects[selected * OBJECT_WORDS + F_OWNER] != player ||
                        state.objects[selected * OBJECT_WORDS + F_TOKEN] != 0 ||
                        state.objects[selected * OBJECT_WORDS + F_SPELL_COPY] != 0 ||
                        (library_search_quality(
                             actions, state.objects[selected * OBJECT_WORDS + F_DEFINITION]) != 1 &&
                            !(private_search && observed_opponent)))) {
        fail(header, ERR_STALE);
        return false;
    }
    if (header[H_BOUNDARY_GROUP] == 2147483647 ||
        (selected && !selected_top &&
            state.objects[selected * OBJECT_WORDS + F_INCARNATION] == 2147483647) ||
        library.count > LIBRARY_SHUFFLE_CAPACITY) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    EntryReservations reservations = {};
    // Reserve this operation's search/shuffle and optional reveal/movement
    // before entry preparation or any public transition. Earlier spell effects
    // (such as a sacrifice) remain committed if this operation is refused.
    reservations.events = 1;
    reservations.traces = state.tracing ? 2 : 0;
    if (selected && target_zone != Z_BATTLEFIELD) {
        reservations.events += int(!private_search) + int(!selected_top);
        reservations.traces +=
            state.tracing ? int(!private_search) + int(!selected_top) + int(selected_top) : 0;
    }
    PreparedPermanentEntry entry;
    if (selected && target_zone == Z_BATTLEFIELD) {
        if (!prepare_ordinary_entry(actions, selected, player, reservations, entry) ||
            !validate_entry_reservations(actions, reservations)) {
            return false;
        }
        if (!creature_search && !planeswalker_entry) {
            entry.tapped = 1;
        }
    }
    if (!validate_entry_reservations(actions, reservations)) {
        return false;
    }
    int found_definition = selected ? state.objects[selected * OBJECT_WORDS + F_DEFINITION] : 0;
    int found_creature = selected ? state.objects[selected * OBJECT_WORDS + F_CREATURE] : 0;
    if (selected && !selected_top &&
        required_subscriptions(actions, selected, found_definition) >
            SUBSCRIPTIONS - header[H_SUBSCRIPTION_COUNT]) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    if (selected && !selected_top &&
        !validate_zone_movement(
            header, state.objects + selected * OBJECT_WORDS, target_zone, actions.source_info)) {
        return false;
    }
    int order[LIBRARY_SHUFFLE_CAPACITY];
    int count = 0;
    bool fully_ordered = true;
    for (int slot = 1; slot < state.slots; ++slot) {
        const int *object = state.objects + slot * OBJECT_WORDS;
        if (object[F_ZONE] == Z_LIBRARY && object[F_OWNER] == player) {
            fully_ordered &= actions.turn_objects[slot * TURN_OBJECT_WORDS + TO_LIBRARY_RANK] >= 0;
            if (slot != selected || selected_top) {
                order[count++] = slot;
            }
        }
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
    }
    if (!fully_ordered || planeswalker_entry) {
        // This battlefield search also advances the empty/singleton shuffle.
        shuffle_random(random);
    }
    // All legality, capacity and random-plan checks precede public transitions.
    ++header[H_BOUNDARY_GROUP];
    begin_turn_events(header, CONT_RESOLVE_EFFECT);
    trace(header, state.logs, T_SEARCH_BASIC_LAND, frame[FR_SOURCE], frame[FR_INCARNATION],
        frame[FR_INSTANCE], selected, player, header[H_BOUNDARY_GROUP], state.tracing);
    if (selected) {
        int incarnation = state.objects[selected * OBJECT_WORDS + F_INCARNATION];
        // CR701.23e: the battlefield destination makes the land public, but
        // this search contains no separate reveal instruction or occurrence.
        if (target_zone != Z_BATTLEFIELD && !private_search) {
            turn_event(header, state.events, EV_CARD_REVEALED, selected, incarnation, player, 0);
            trace(header, state.logs, T_REVEAL, selected, incarnation, frame[FR_INSTANCE],
                found_definition, player, header[H_BOUNDARY_GROUP], state.tracing);
        }
        if (target_zone == Z_BATTLEFIELD) {
            commit_ordinary_entry(actions, entry, header[H_BOUNDARY_GROUP], frame[FR_INSTANCE]);
        } else if (!selected_top) {
            move_object(header, state.objects, state.events, selected, target_zone,
                header[H_BOUNDARY_GROUP], state.logs, state.tracing, actions.source_info);
        }
        if (header[H_MODE] == M_ERROR) {
            return false;
        }
        if (!selected_top) {
            int *object = state.objects + selected * OBJECT_WORDS;
            object[F_DEFINITION] = object[F_PRINTED_DEFINITION] = found_definition;
            object[F_CREATURE] = object[F_PRINTED_CREATURE] = found_creature;
            actions.turn_objects[selected * TURN_OBJECT_WORDS + TO_LIBRARY_RANK] = -1;
            clear_library_interval(actions.turn_objects + selected * TURN_OBJECT_WORDS);
            bind_source_abilities(actions, selected);
        }
    }
    if (planeswalker_entry && selected && !finish_permanent_entry_group(actions, state.effects)) {
        return false;
    }
    for (int index = 0; index < count; ++index) {
        clear_library_interval(actions.turn_objects + order[index] * TURN_OBJECT_WORDS);
        actions.turn_objects[order[index] * TURN_OBJECT_WORDS + TO_LIBRARY_RANK] =
            fully_ordered ? index : -1;
    }
    header[H_SHUFFLE_RNG] = (int)random;
    turn_event(header, state.events, EV_LIBRARY_SHUFFLED, 0, 0, player, -1);
    state.events[(header[H_EVENT_COUNT] - 1) * EVENT_WORDS + E_AMOUNT] = count;
    trace(header, state.logs, T_SHUFFLE, 0, 0, frame[FR_INSTANCE], count, fully_ordered,
        header[H_BOUNDARY_GROUP], state.tracing);
    if (selected_top && selected) {
        // Shuffle the complete library first, then promote the exact selected
        // physical card without a zone/incarnation change or guessed middle order.
        int selected_rank = actions.turn_objects[selected * TURN_OBJECT_WORDS + TO_LIBRARY_RANK];
        for (int index = 0; index < count; ++index) {
            int &rank = actions.turn_objects[order[index] * TURN_OBJECT_WORDS + TO_LIBRARY_RANK];
            if (rank >= 0 && rank < selected_rank) {
                ++rank;
            }
        }
        actions.turn_objects[selected * TURN_OBJECT_WORDS + TO_LIBRARY_RANK] = 0;
        trace(header, state.logs, T_LIBRARY_PLACEMENT, selected,
            state.objects[selected * OBJECT_WORDS + F_INCARNATION], frame[FR_INSTANCE],
            LIBRARY_PLACEMENT_TOP, player, header[H_BOUNDARY_GROUP], state.tracing);
    }
    finish_resolution_choice(header);
    ++header[H_PC];
    header[H_MODE] = M_MATCH;
    return false;
}

// CR 608.2h: inspect the current controller's represented zone membership.
__device__ bool effect_read_controller_library_empty(const EffectState &state) {
    int player = effect_frame(state)[FR_CONTROLLER];
    if (player < 0 || player >= PLAYER_COUNT) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    LibraryView library;
    if (!inspect_library(state.header, state.objects, state.actions->turn_objects, state.slots,
            player, library)) {
        return false;
    }
    state.header[H_VALUE] = !library.count;
    return true;
}

// CR 104.1/104.2b: an explicit win ends resolution immediately, before SBAs.
__device__ bool effect_win_controller(const EffectState &state) {
    int player = effect_frame(state)[FR_CONTROLLER];
    if (player < 0 || player >= PLAYER_COUNT) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    state.header[H_WINNER] = player;
    state.header[H_MODE] = M_FINISHED;
    trace(state.header, state.logs, T_GAME_OVER, 0, 0, 0, player, 0, state.header[H_BOUNDARY_GROUP],
        state.tracing);
    return true;
}
