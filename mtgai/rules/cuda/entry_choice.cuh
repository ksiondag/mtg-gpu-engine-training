// Scoped entry consumers share these existing duration predicates.
__device__ bool duration_target(const ActionState &state, const int *row);
__device__ bool duration_ended(const ActionState &state, const int *row);

// A frame-less entry request belongs only to its actual ended exile duration.
// The original source may have left; the returning subject keeps its exile lifetime.
__device__ int pending_entry_duration(const ActionState &state) {
    const int *h = state.header;
    int subject = h[H_CHOICE_SUBJECT];
    if (subject <= 0 || subject >= state.slots || h[H_CHOICE_PLAYER] < 0 ||
        h[H_CHOICE_PLAYER] >= PLAYER_COUNT) {
        return -1;
    }
    const int *object = state.objects + subject * OBJECT_WORDS;
    if (object[F_INCARNATION] != h[H_CHOICE_SUBJECT_INCARNATION] ||
        object[F_OWNER] != h[H_CHOICE_PLAYER] || object[F_TOKEN] != 0) {
        return -1;
    }
    for (int index = 0; index < ZONE_DURATIONS; ++index) {
        const int *row = h + ZONE_DURATION_HEADER + index * ZONE_DURATION_WORDS;
        if (row[ZD_TARGET] == subject && row[ZD_TARGET_INCARNATION] == object[F_INCARNATION] &&
            duration_target(state, row) && duration_ended(state, row)) {
            return index;
        }
    }
    return -1;
}

// Read-only preflight shared with the actual effective-Aura answer consumer.
// Other object filters retain the ordinary resolving-frame identity contract.
__device__ int pending_effective_aura_entry(const ActionState &state) {
    const int *h = state.header;
    int subject = h[H_CHOICE_SUBJECT];
    if (h[H_MODE] != M_OBJECT_CHOICE || h[H_CHOICE_KIND] != CHOICE_KIND_OBJECT ||
        h[H_CHOICE_FILTER] != OBJECT_CHOICE_FILTER_EFFECTIVE_AURA_ENTRY_HOST ||
        h[H_CHOICE_REQUEST] <= 0 || h[H_CHOICE_PLAYER] < 0 || h[H_CHOICE_PLAYER] >= PLAYER_COUNT ||
        h[H_CHOICE_ANSWER] != -1 || h[H_CHOICE_SLOT] || h[H_CHOICE_INCARNATION] ||
        h[H_STACK_COUNT] < 0 || h[H_STACK_COUNT] > QUEUE || subject <= 0 ||
        subject >= state.slots) {
        return 0;
    }
    const int *object = state.objects + subject * OBJECT_WORDS;
    const int *memory = state.turn_objects + subject * TURN_OBJECT_WORDS;
    if (object[F_INCARNATION] < 0 || object[F_INCARNATION] >= 2147483646 ||
        object[F_INCARNATION] != h[H_CHOICE_SUBJECT_INCARNATION] || object[F_ZONE] < 0 ||
        object[F_ZONE] == Z_BATTLEFIELD ||
        memory[TO_ENTRY_PLAN_LIFETIME] != object[F_INCARNATION] + 1 || memory[TO_ENTRY_PLAN_HOST] ||
        memory[TO_ENTRY_PLAN_HOST_LIFETIME]) {
        return 0;
    }
    if (object[F_ZONE] != Z_VOID) {
        const int *definition = effective_entry_definition(state, subject);
        if (!definition || definition[CARD_ENCHANT_FILTER] != h[H_CHOICE_DEFINITION]) {
            return 0;
        }
    }
    if (h[H_CHOICE_FRAME]) {
        return resolution_choice_identity(state, h[H_CHOICE_PLAYER], h[H_CHOICE_REQUEST])
                   ? M_RESOLVE
                   : 0;
    }
    return pending_entry_duration(state) >= 0 ? M_ZONE_RETURN : 0;
}

// Before an answer, the captured word is the producer's prepared entry face.
// Ordinary/copy entries require their physical/donor identity or the unchanged
// observed land transaction; a created token has its vacant slot and resolving frame.
__device__ const int *pending_entry_behold_definition(
    const ActionState &state, int &error, const int *land_request, const int *observation) {
    const int *h = state.header;
    const int *definition = card_definition(state, h[H_CHOICE_DEFINITION]);
    error = definition ? 0 : ERR_UNKNOWN;
    int subject = h[H_CHOICE_SUBJECT];
    if (!definition) {
        return nullptr;
    }
    if (h[H_MODE] != M_OBJECT_CHOICE || h[H_CHOICE_KIND] != CHOICE_KIND_ENTRY_BEHOLD ||
        h[H_CHOICE_REQUEST] <= 0 || h[H_CHOICE_PLAYER] < 0 || h[H_CHOICE_PLAYER] >= PLAYER_COUNT ||
        h[H_CHOICE_SLOT] || h[H_CHOICE_INCARNATION] || h[H_STACK_COUNT] < 0 ||
        h[H_STACK_COUNT] > QUEUE || subject <= 0 || subject >= state.slots ||
        h[H_CHOICE_ANSWER] != -1 ||
        state.objects[subject * OBJECT_WORDS + F_INCARNATION] != h[H_CHOICE_SUBJECT_INCARNATION]) {
        error = ERR_STALE;
        return nullptr;
    }
    const int *object = state.objects + subject * OBJECT_WORDS;
    if (h[H_CHOICE_FRAME]
            ? h[H_CHOICE_FILTER] != M_RESOLVE ||
                  !resolution_choice_identity(state, h[H_CHOICE_PLAYER], h[H_CHOICE_REQUEST])
        : h[H_CHOICE_FILTER] == M_ZONE_RETURN
            ? pending_entry_duration(state) < 0
            : h[H_CHOICE_FILTER] != M_PRIORITY || object[F_ZONE] != Z_HAND ||
                  object[F_OWNER] != h[H_CHOICE_PLAYER]) {
        error = ERR_STALE;
        return nullptr;
    }
    if (object[F_INCARNATION] < 0 || object[F_INCARNATION] >= 2147483646) {
        error = ERR_STALE;
        return nullptr;
    }
    if (object[F_ZONE] == Z_VOID) {
        if (!h[H_CHOICE_FRAME] || h[H_STACK_COUNT] <= 0 || h[H_STACK_COUNT] > QUEUE ||
            !resolution_choice_identity(state, h[H_CHOICE_PLAYER], h[H_CHOICE_REQUEST])) {
            error = ERR_STALE;
            return nullptr;
        }
    } else {
        const int *current = effective_entry_definition(state, subject);
        // An observed ordinary land has not committed its public face yet.
        // Reuse the same unconsumed disclosure that prepared this exact request;
        // do not install a definition or advance its observation cursor here.
        bool observed_land =
            !current && object[F_DEFINITION] < 0 && object[F_PRINTED_DEFINITION] < 0 &&
            object[F_TOKEN] == 0 && object[F_ZONE] == Z_HAND &&
            object[F_OWNER] == h[H_CHOICE_PLAYER] && object[F_CONTROLLER] == h[H_CHOICE_PLAYER] &&
            !h[H_CHOICE_FRAME] && h[H_CHOICE_FILTER] == M_PRIORITY &&
            h[H_ACTIVE] == h[H_CHOICE_PLAYER] && h[H_PRIORITY] == h[H_CHOICE_PLAYER] &&
            land_request && observation && definition[CARD_KIND] == CARD_KIND_LAND &&
            land_request[ANN_KIND] == ANN_KIND_PLAY_LAND && land_request[ANN_SLOT] == subject &&
            land_request[ANN_INCARNATION] == h[H_CHOICE_SUBJECT_INCARNATION] &&
            observation[ACTION_OBS_KIND] == ANN_KIND_PLAY_LAND &&
            observation[ACTION_OBS_SLOT] == subject &&
            observation[ACTION_OBS_INCARNATION] == h[H_CHOICE_SUBJECT_INCARNATION] &&
            observation[ACTION_OBS_DEFINITION] == definition[CARD_DEFINITION];
        if ((!current || current[CARD_DEFINITION] != definition[CARD_DEFINITION]) &&
            !observed_land) {
            error = ERR_STALE;
            return nullptr;
        }
    }
    return definition;
}

// Shared Behold witness contract: current controlled permanent or own physical hand card.
__device__ bool validate_behold_witness(const ActionState &state, int subtype, int slot,
    int incarnation, int definition, int player, int &events) {
    if (slot <= 0 || slot >= state.slots ||
        state.objects[slot * OBJECT_WORDS + F_INCARNATION] != incarnation) {
        fail(state.header, ERR_STALE);
        return false;
    }
    const int *object = state.objects + slot * OBJECT_WORDS;
    int subtypes = -1;
    if (object[F_ZONE] == Z_BATTLEFIELD && object[F_CONTROLLER] == player) {
        const int *stats = state.stats + slot * STAT_WORDS;
        if (stats[STAT_INCARNATION] == object[F_INCARNATION]) {
            subtypes = stats[STAT_SUBTYPES];
        }
        if (definition) {
            fail(state.header, ERR_COMMAND);
            return false;
        }
    } else if (object[F_ZONE] == Z_HAND && object[F_OWNER] == player) {
        definition = definition ? definition : object[F_DEFINITION];
        if (definition <= 0) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
        if (object[F_TOKEN] != 0) {
            fail(state.header, object[F_TOKEN] < 0 ? ERR_UNKNOWN : ERR_COMMAND);
            return false;
        }
        if (object[F_DEFINITION] > 0 && object[F_DEFINITION] != definition) {
            fail(state.header, ERR_COMMAND);
            return false;
        }
        const int *printed = card_definition(state, definition);
        const int *stats = state.stats + slot * STAT_WORDS;
        subtypes = stats[STAT_INCARNATION] == object[F_INCARNATION] && stats[STAT_SUBTYPES] >= 0
                       ? stats[STAT_SUBTYPES]
                   : printed ? printed[CARD_SUBTYPES]
                             : -1;
        ++events;
    } else {
        fail(state.header, ERR_COMMAND);
        return false;
    }
    if (subtypes < 0 || !(subtypes & subtype)) {
        fail(state.header, subtypes < 0 ? ERR_UNKNOWN : ERR_COMMAND);
        return false;
    }
    return true;
}

__device__ void commit_behold_witness(
    const ActionState &state, int slot, int definition, int player, int instance) {
    if (!slot || state.objects[slot * OBJECT_WORDS + F_ZONE] != Z_HAND) {
        return;
    }
    int *object = state.objects + slot * OBJECT_WORDS;
    if (definition) {
        object[F_DEFINITION] = object[F_PRINTED_DEFINITION] = definition;
    }
    state.turn_objects[slot * TURN_OBJECT_WORDS + TO_CARD_PUBLIC_LIFETIME] = object[F_INCARNATION];
    turn_event(
        state.header, state.events, EV_CARD_REVEALED, slot, object[F_INCARNATION], player, 0);
    trace(state.header, state.logs, T_REVEAL, slot, object[F_INCARNATION], instance,
        object[F_DEFINITION], player, state.header[H_BOUNDARY_GROUP], state.tracing);
}

// Ordinary as-enters choices suspend entry itself, never trigger placement.
// Color indices 0..4 name WUBRG; -1 is an unknown imported choice. The
// lifetime is independent of characteristics, so control/color changes preserve it.
__device__ bool prepare_entry_color(
    const ActionState &state, int slot, const int *definition, int player) {
    if (!definition[CARD_ENTRY_COLOR_CHOICE]) {
        return true;
    }
    int *header = state.header;
    int lifetime = state.objects[slot * OBJECT_WORDS + F_INCARNATION];
    if (!header[H_CHOICE_KIND]) {
        int frame = header[H_MODE] == M_RESOLVE && header[H_STACK_COUNT]
                        ? state.stack[(header[H_STACK_COUNT] - 1) * FRAME_WORDS + FR_INSTANCE]
                        : 0;
        bool returning = header[H_MODE] == M_ZONE_RETURN;
        if (begin_resolution_choice(
                state, CHOICE_KIND_ENTRY_COLOR, player, frame, slot, lifetime)) {
            header[H_CHOICE_FILTER] = returning ? M_ZONE_RETURN : frame ? M_RESOLVE : M_PRIORITY;
        }
        return false;
    }
    if (header[H_CHOICE_KIND] != CHOICE_KIND_ENTRY_COLOR || header[H_CHOICE_PLAYER] != player ||
        header[H_CHOICE_SUBJECT] != slot || header[H_CHOICE_SUBJECT_INCARNATION] != lifetime ||
        header[H_CHOICE_ANSWER] < 0 || header[H_CHOICE_ANSWER] >= 5) {
        fail(header, ERR_STALE);
        return false;
    }
    return true;
}

__device__ void commit_entry_color(const ActionState &state, int slot, const int *definition) {
    int *memory = state.turn_objects + slot * TURN_OBJECT_WORDS;
    memory[TO_CHOSEN_COLOR_LIFETIME] = state.objects[slot * OBJECT_WORDS + F_INCARNATION];
    memory[TO_CHOSEN_COLOR] = -2; // No entry choice belongs to this lifetime.
    if (definition[CARD_ENTRY_COLOR_CHOICE]) {
        memory[TO_CHOSEN_COLOR] = state.header[H_CHOICE_ANSWER];
        finish_resolution_choice(state.header);
        state.header[H_ENTRY_ANNOUNCEMENT] = 0;
    }
}

__device__ bool apply_entry_color_answer(const ActionState &state, const int *command) {
    int *header = state.header;
    int slot = header[H_CHOICE_SUBJECT];
    if (command[C_KIND] != CMD_CHOOSE_RESOLUTION ||
        command[RESOLUTION_CHOICE_CMD_PLAYER] != header[H_CHOICE_PLAYER] ||
        command[RESOLUTION_CHOICE_CMD_REQUEST] != header[H_CHOICE_REQUEST] ||
        command[RESOLUTION_CHOICE_CMD_VALUE] < 0 || command[RESOLUTION_CHOICE_CMD_VALUE] >= 5) {
        fail(header, ERR_COMMAND);
        return false;
    }
    if (slot <= 0 || slot >= state.slots ||
        state.objects[slot * OBJECT_WORDS + F_INCARNATION] !=
            header[H_CHOICE_SUBJECT_INCARNATION] ||
        (header[H_CHOICE_FRAME] &&
            !resolution_choice_identity(state, command[RESOLUTION_CHOICE_CMD_PLAYER],
                command[RESOLUTION_CHOICE_CMD_REQUEST]))) {
        fail(header, ERR_STALE);
        return false;
    }
    header[H_CHOICE_ANSWER] = command[RESOLUTION_CHOICE_CMD_VALUE];
    header[H_MODE] = header[H_CHOICE_FILTER];
    ++header[H_COMMAND];
    return true;
}

// Pre-entry envelope borrows existing choice storage. The source's old lifetime
// binds the request; witness lifetime/identity are separate, event-time inputs.
__device__ bool prepare_entry_behold(
    const ActionState &state, int slot, const int *definition, int player) {
    if (definition[CARD_ENTRY_POLICY] != ENTRY_POLICY_TAPPED_UNLESS_BEHOLD) {
        return true;
    }
    int *header = state.header;
    int incarnation = state.objects[slot * OBJECT_WORDS + F_INCARNATION];
    if (!header[H_CHOICE_KIND]) {
        int frame = header[H_MODE] == M_RESOLVE && header[H_STACK_COUNT]
                        ? state.stack[(header[H_STACK_COUNT] - 1) * FRAME_WORDS + FR_INSTANCE]
                        : 0;
        bool returning = header[H_MODE] == M_ZONE_RETURN;
        if (begin_resolution_choice(
                state, CHOICE_KIND_ENTRY_BEHOLD, player, frame, slot, incarnation)) {
            header[H_CHOICE_FILTER] = returning ? M_ZONE_RETURN : frame ? M_RESOLVE : M_PRIORITY;
            header[H_CHOICE_SLOT] = header[H_CHOICE_INCARNATION] = 0;
            // Until answered, this word is the actual prepared entry face.
            // The answer replaces it with the witness disclosure definition.
            header[H_CHOICE_DEFINITION] = definition[CARD_DEFINITION];
        }
        return false;
    }
    if (header[H_CHOICE_KIND] != CHOICE_KIND_ENTRY_BEHOLD || header[H_CHOICE_PLAYER] != player ||
        header[H_CHOICE_SUBJECT] != slot || header[H_CHOICE_SUBJECT_INCARNATION] != incarnation ||
        header[H_CHOICE_ANSWER] < 0 || header[H_CHOICE_ANSWER] > 1) {
        fail(header, ERR_STALE);
        return false;
    }
    int events = 0;
    return !header[H_CHOICE_ANSWER] ||
           validate_behold_witness(state, definition[CARD_BEHOLD_SUBTYPE], header[H_CHOICE_SLOT],
               header[H_CHOICE_INCARNATION], header[H_CHOICE_DEFINITION], player, events);
}

__device__ void commit_entry_behold(
    const ActionState &state, int slot, const int *definition, int player, int instance) {
    if (definition[CARD_ENTRY_POLICY] != ENTRY_POLICY_TAPPED_UNLESS_BEHOLD) {
        return;
    }
    int *header = state.header;
    if (header[H_CHOICE_ANSWER]) {
        commit_behold_witness(
            state, header[H_CHOICE_SLOT], header[H_CHOICE_DEFINITION], player, instance);
    }
    header[H_CHOICE_SLOT] = header[H_CHOICE_INCARNATION] = header[H_CHOICE_DEFINITION] = 0;
    finish_resolution_choice(header);
    header[H_ENTRY_ANNOUNCEMENT] = 0;
}

// The answer names an immutable announcement input row, rather than packing a
// private identity into a slot number. It carries source and witness lifetimes.
__device__ bool apply_entry_behold_answer(const ActionState &state, const int *command,
    const int *announcements, int capacity, const int *observations) {
    int *header = state.header;
    int index = command[RESOLUTION_CHOICE_CMD_VALUE];
    int player = command[RESOLUTION_CHOICE_CMD_PLAYER];
    if (command[C_KIND] != CMD_CHOOSE_RESOLUTION || player != header[H_CHOICE_PLAYER] ||
        command[RESOLUTION_CHOICE_CMD_REQUEST] != header[H_CHOICE_REQUEST] || index < 0 ||
        index >= capacity) {
        fail(header, ERR_COMMAND);
        return false;
    }
    const int *request = announcements + index * ANNOUNCEMENT_WORDS;
    int source = header[H_CHOICE_SUBJECT];
    if (source <= 0 || source >= state.slots || request[ANN_SLOT] != source ||
        request[ANN_INCARNATION] != header[H_CHOICE_SUBJECT_INCARNATION] ||
        state.objects[source * OBJECT_WORDS + F_INCARNATION] !=
            header[H_CHOICE_SUBJECT_INCARNATION] ||
        (header[H_CHOICE_FRAME] &&
            !resolution_choice_identity(state, player, header[H_CHOICE_REQUEST]))) {
        fail(header, ERR_STALE);
        return false;
    }
    int face_error = 0;
    int original = header[H_ENTRY_ANNOUNCEMENT];
    int observed = header[H_ACTION_OBSERVATION_INDEX];
    const int *land_request =
        original >= 0 && original < header[H_ANNOUNCEMENT_COUNT] && original < capacity
            ? announcements + original * ANNOUNCEMENT_WORDS
            : nullptr;
    const int *observation = observations && observed >= 0 &&
                                     observed < header[H_ACTION_OBSERVATION_COUNT] &&
                                     header[H_ACTION_OBSERVATION_COUNT] <= ACTION_OBSERVATIONS
                                 ? observations + observed * ACTION_OBSERVATION_WORDS
                                 : nullptr;
    const int *definition =
        pending_entry_behold_definition(state, face_error, land_request, observation);
    if (header[H_CHOICE_ANSWER] != -1 || !definition ||
        definition[CARD_ENTRY_POLICY] != ENTRY_POLICY_TAPPED_UNLESS_BEHOLD) {
        fail(header, face_error ? face_error : ERR_STALE);
        return false;
    }
    int witness = request[ANN_BEHOLD_SLOT], events = 0;
    if ((!witness && (request[ANN_BEHOLD_INCARNATION] || request[ANN_BEHOLD_DEFINITION])) ||
        (witness &&
            !validate_behold_witness(state, definition[CARD_BEHOLD_SUBTYPE], witness,
                request[ANN_BEHOLD_INCARNATION], request[ANN_BEHOLD_DEFINITION], player, events))) {
        if (header[H_MODE] != M_ERROR) {
            fail(header, ERR_COMMAND);
        }
        return false;
    }
    header[H_CHOICE_ANSWER] = int(witness != 0);
    header[H_CHOICE_SLOT] = witness;
    header[H_CHOICE_INCARNATION] = request[ANN_BEHOLD_INCARNATION];
    header[H_CHOICE_DEFINITION] = request[ANN_BEHOLD_DEFINITION];
    header[H_MODE] = header[H_CHOICE_FILTER];
    ++header[H_COMMAND];
    return true;
}

// Private scratch protocol, bound to the unchanged pre-entry lifetime. Zero
// is unselected; a negative key retains a provisional copied result awaiting
// its newly gained replacement; a positive key is final. No gameplay is stored.
enum EntryCopyStage {
    ENTRY_COPY_INVALID,
    ENTRY_COPY_UNSELECTED,
    ENTRY_COPY_PROVISIONAL,
    ENTRY_COPY_FINAL
};

__device__ inline EntryCopyStage entry_copy_stage(int encoded, int lifetime) {
    if (lifetime < 0 || lifetime >= 2147483646) {
        return ENTRY_COPY_INVALID;
    }
    int key = lifetime + 1;
    return encoded == 0      ? ENTRY_COPY_UNSELECTED
           : encoded == key  ? ENTRY_COPY_FINAL
           : encoded == -key ? ENTRY_COPY_PROVISIONAL
                             : ENTRY_COPY_INVALID;
}

__device__ bool write_entry_copy_stage(
    int *header, int *memory, int lifetime, EntryCopyStage stage) {
    if (lifetime < 0 || lifetime >= 2147483646) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    if (stage != ENTRY_COPY_FINAL && stage != ENTRY_COPY_PROVISIONAL) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    int key = lifetime + 1;
    memory[TO_ENTRY_COPY_LIFETIME] = stage == ENTRY_COPY_FINAL ? key : -key;
    return true;
}

// A donor's current abilities decide the conditional exception; layer-1 text
// supplies inherited abilities even when a later layer removes them.
__device__ bool current_has_vanishing(const ActionState &state, int slot) {
    const int *object = state.objects + slot * OBJECT_WORDS;
    if (ability_loss_timestamp(state.effects, state.objects, state.subscriptions,
            state.header[H_SUBSCRIPTION_COUNT], slot, state.slots)) {
        return false;
    }
    for (int index = 0; index < state.header[H_SUBSCRIPTION_COUNT]; ++index) {
        const int *row = state.subscriptions + index * SUB_WORDS;
        if (row[SUB_SOURCE] == slot && row[SUB_INCARNATION] == object[F_INCARNATION] &&
            row[SUB_DEFINITION] == object[F_DEFINITION] && row[SUB_EVENT] == EV_LAST_TIME_REMOVED &&
            row[SUB_ACTIVE] && row[SUB_ENABLED] &&
            (row[SUB_SOURCE_BINDING] != BIND_COPIABLE_ADDITION ||
                row[SUB_COPY_LAYER_TIMESTAMP] ==
                    copiable_layer_timestamp(state.effects, slot, object[F_INCARNATION]))) {
            return true;
        }
    }
    return false;
}

__device__ int inherited_vanishing_counters(
    const ActionState &state, int source, int incarnation, int layer) {
    long long total = 0;
    for (int index = 0; index < state.header[H_SUBSCRIPTION_COUNT]; ++index) {
        const int *row = state.subscriptions + index * SUB_WORDS;
        if (row[SUB_SOURCE_BINDING] == BIND_COPIABLE_ADDITION && row[SUB_SOURCE] == source &&
            row[SUB_INCARNATION] == incarnation && row[SUB_COPY_LAYER_TIMESTAMP] == layer &&
            row[SUB_EVENT] == EV_LAST_TIME_REMOVED) {
            if (row[SUB_PREDICATE_VALUE] < 0) {
                fail(state.header, ERR_PROGRAM);
                return -1;
            }
            total += row[SUB_PREDICATE_VALUE];
        }
    }
    if (total > 2147483647) {
        fail(state.header, ERR_CAPACITY);
        return -1;
    }
    return int(total);
}

__device__ bool entry_copy_donor(const ActionState &state, int slot, int incarnation) {
    if (!live_source(state.objects, slot, incarnation, state.slots)) {
        fail(state.header, ERR_STALE);
        return false;
    }
    const int *stats = state.stats + slot * STAT_WORDS;
    if (stats[STAT_INCARNATION] != incarnation || stats[STAT_TYPES] < 0) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    if (!(stats[STAT_TYPES] & TYPE_CREATURE)) {
        fail(state.header, ERR_COMMAND);
        return false;
    }
    return true;
}

__device__ bool prepare_entry_copy(const ActionState &state, int slot, int controller,
    const int *&definition, PreparedPermanentEntry &entry) {
    if (!definition[CARD_ENTRY_COPY]) {
        return true;
    }
    int *header = state.header;
    int lifetime = state.objects[slot * OBJECT_WORDS + F_INCARNATION];
    int *memory = state.turn_objects + slot * TURN_OBJECT_WORDS;
    EntryCopyStage stage = entry_copy_stage(memory[TO_ENTRY_COPY_LIFETIME], lifetime);
    if (stage == ENTRY_COPY_INVALID) {
        fail(header, ERR_STALE);
        return false;
    }
    if (stage != ENTRY_COPY_FINAL) {
        const int *rule = definition;
        if (stage == ENTRY_COPY_PROVISIONAL) {
            int previous = memory[TO_ENTRY_COPY_DONOR];
            if (!entry_copy_donor(state, previous, memory[TO_ENTRY_COPY_DONOR_LIFETIME])) {
                return false;
            }
            rule = card_definition(state, state.objects[previous * OBJECT_WORDS + F_DEFINITION]);
            // The admitted copy family has one typed exception policy. Future
            // heterogeneous policies require explicit retained-rule storage.
            if (!rule || !rule[CARD_ENTRY_COPY] ||
                rule[CARD_COPY_VANISHING_ABILITY] != definition[CARD_COPY_VANISHING_ABILITY] ||
                rule[CARD_COPY_VANISHING_COUNTERS] != definition[CARD_COPY_VANISHING_COUNTERS]) {
                fail(header, ERR_UNSUPPORTED);
                return false;
            }
        } else {
            memory[TO_ENTRY_COPY_DONOR] = memory[TO_ENTRY_COPY_DONOR_LIFETIME] = 0;
        }
        memory[TO_ENTRY_PLAN_HOST] = memory[TO_ENTRY_PLAN_HOST_LIFETIME] = 0;
        if (header[H_CHOICE_KIND]) {
            fail(header, ERR_STALE);
            return false;
        }
        int frame = header[H_MODE] == M_RESOLVE && header[H_STACK_COUNT]
                        ? state.stack[(header[H_STACK_COUNT] - 1) * FRAME_WORDS + FR_INSTANCE]
                        : 0;
        // Freeze the untargeted candidate lifetimes in the existing native menu.
        for (int candidate = 1; candidate < state.slots; ++candidate) {
            state.choice_options[candidate] = 0;
            const int *object = state.objects + candidate * OBJECT_WORDS;
            if (object[F_ZONE] != Z_BATTLEFIELD) {
                continue;
            }
            const int *stats = state.stats + candidate * STAT_WORDS;
            if (stats[STAT_INCARNATION] != object[F_INCARNATION] || stats[STAT_TYPES] < 0) {
                fail(header, ERR_UNKNOWN);
                return false;
            }
            if (stats[STAT_TYPES] & TYPE_CREATURE) {
                state.choice_options[candidate] = object[F_INCARNATION];
            }
        }
        bool returning = header[H_MODE] == M_ZONE_RETURN;
        if (begin_resolution_choice(
                state, CHOICE_KIND_ENTRY_COPY, controller, frame, slot, lifetime)) {
            header[H_CHOICE_FILTER] = returning ? M_ZONE_RETURN : frame ? M_RESOLVE : M_PRIORITY;
            header[H_CHOICE_DEFINITION] = rule[CARD_DEFINITION];
        }
        return false;
    }
    int donor = memory[TO_ENTRY_COPY_DONOR];
    if (!donor) {
        return true;
    }
    int incarnation = memory[TO_ENTRY_COPY_DONOR_LIFETIME];
    if (!entry_copy_donor(state, donor, incarnation)) {
        return false;
    }
    const int *copied = card_definition(state, state.objects[donor * OBJECT_WORDS + F_DEFINITION]);
    if (!copied || !entry_permanent_kind(copied[CARD_KIND])) {
        fail(header, ERR_UNSUPPORTED);
        return false;
    }
    entry.donor = donor;
    entry.donor_incarnation = incarnation;
    entry.donor_layer = copiable_layer_timestamp(state.effects, donor, incarnation);
    entry.inherited_boundary = header[H_SUBSCRIPTION_COUNT];
    for (int index = 0; index < entry.inherited_boundary; ++index) {
        const int *row = state.subscriptions + index * SUB_WORDS;
        entry.inherited_count += row[SUB_SOURCE_BINDING] == BIND_COPIABLE_ADDITION &&
                                 row[SUB_SOURCE] == donor && row[SUB_INCARNATION] == incarnation &&
                                 row[SUB_COPY_LAYER_TIMESTAMP] == entry.donor_layer;
    }
    entry.time_counters =
        inherited_vanishing_counters(state, donor, incarnation, entry.donor_layer);
    if (entry.time_counters < 0) {
        return false;
    }
    if (definition[CARD_COPY_VANISHING_ABILITY] && !current_has_vanishing(state, donor)) {
        entry.vanishing_ability = definition[CARD_COPY_VANISHING_ABILITY];
        if (entry.time_counters > 2147483647 - definition[CARD_COPY_VANISHING_COUNTERS]) {
            fail(header, ERR_CAPACITY);
            return false;
        }
        entry.time_counters += definition[CARD_COPY_VANISHING_COUNTERS];
    }
    definition = copied;
    return true;
}

__device__ bool apply_entry_copy_answer(const ActionState &state, const int *command) {
    int *header = state.header;
    int slot = header[H_CHOICE_SUBJECT];
    int donor = command[RESOLUTION_CHOICE_CMD_VALUE];
    if (command[C_KIND] != CMD_CHOOSE_RESOLUTION ||
        header[H_CHOICE_KIND] != CHOICE_KIND_ENTRY_COPY ||
        command[RESOLUTION_CHOICE_CMD_PLAYER] != header[H_CHOICE_PLAYER] ||
        command[RESOLUTION_CHOICE_CMD_REQUEST] != header[H_CHOICE_REQUEST] || donor < 0 ||
        donor >= state.slots || slot <= 0 || slot >= state.slots) {
        fail(header, ERR_COMMAND);
        return false;
    }
    if (state.objects[slot * OBJECT_WORDS + F_INCARNATION] !=
            header[H_CHOICE_SUBJECT_INCARNATION] ||
        (header[H_CHOICE_FRAME] && !resolution_choice_identity(
                                       state, header[H_CHOICE_PLAYER], header[H_CHOICE_REQUEST]))) {
        fail(header, ERR_STALE);
        return false;
    }
    int incarnation = donor ? state.objects[donor * OBJECT_WORDS + F_INCARNATION] : 0;
    if (donor && (!state.choice_options[donor] || state.choice_options[donor] != incarnation)) {
        fail(header, ERR_STALE);
        return false;
    }
    if (donor && !entry_copy_donor(state, donor, incarnation)) {
        return false;
    }
    int *memory = state.turn_objects + slot * TURN_OBJECT_WORDS;
    int lifetime = header[H_CHOICE_SUBJECT_INCARNATION];
    EntryCopyStage prior = entry_copy_stage(memory[TO_ENTRY_COPY_LIFETIME], lifetime);
    if (prior != ENTRY_COPY_UNSELECTED && prior != ENTRY_COPY_PROVISIONAL) {
        fail(header, ERR_STALE);
        return false;
    }
    const int *copied =
        donor ? card_definition(state, state.objects[donor * OBJECT_WORDS + F_DEFINITION])
              : nullptr;
    if (donor && !copied) {
        fail(header, ERR_UNSUPPORTED);
        return false;
    }
    EntryCopyStage next =
        donor && copied[CARD_ENTRY_COPY] ? ENTRY_COPY_PROVISIONAL : ENTRY_COPY_FINAL;
    if (!write_entry_copy_stage(header, memory, lifetime, next)) {
        return false;
    }
    // Declining a gained replacement preserves the already selected copy.
    // A successful later copy replaces all earlier copiable exceptions.
    if (donor || prior == ENTRY_COPY_UNSELECTED) {
        memory[TO_ENTRY_COPY_DONOR] = donor;
        memory[TO_ENTRY_COPY_DONOR_LIFETIME] = incarnation;
    }
    int resume = header[H_CHOICE_FILTER];
    finish_resolution_choice(header);
    header[H_MODE] = resume;
    ++header[H_COMMAND];
    return true;
}

__device__ void commit_entry_copy(const ActionState &state, const PreparedPermanentEntry &entry) {
    int *header = state.header;
    int *object = state.objects + entry.slot * OBJECT_WORDS;
    int timestamp =
        entry.inherited_count || entry.vanishing_ability ? ++header[H_EFFECT_TIMESTAMP] : 0;
    for (int index = 0; index < (entry.inherited_count || entry.vanishing_ability
                                        ? entry.inherited_boundary + state.template_count
                                        : 0);
        ++index) {
        bool inherited = index < entry.inherited_boundary;
        const int *descriptor =
            inherited ? state.subscriptions + index * SUB_WORDS
                      : state.templates + (index - entry.inherited_boundary) * SUB_WORDS;
        if (descriptor[SUB_SOURCE_BINDING] != BIND_COPIABLE_ADDITION ||
            (inherited ? (descriptor[SUB_SOURCE] != entry.donor ||
                             descriptor[SUB_INCARNATION] != entry.donor_incarnation ||
                             descriptor[SUB_COPY_LAYER_TIMESTAMP] != entry.donor_layer)
                       : (!entry.vanishing_ability ||
                             descriptor[SUB_DEFINITION] != entry.physical_definition ||
                             descriptor[SUB_ABILITY] != entry.vanishing_ability))) {
            continue;
        }
        int *row = state.subscriptions + header[H_SUBSCRIPTION_COUNT]++ * SUB_WORDS;
        for (int word = 0; word < SUB_WORDS; ++word) {
            row[word] = descriptor[word];
        }
        row[SUB_SOURCE] = entry.slot;
        row[SUB_INCARNATION] = object[F_INCARNATION];
        row[SUB_DEFINITION] = object[F_DEFINITION];
        row[SUB_CONTROLLER] = entry.controller;
        row[SUB_ACTIVE] = row[SUB_ENABLED] = 1;
        row[SUB_TIMESTAMP] = timestamp;
        row[SUB_COPY_LAYER_TIMESTAMP] = 0;
        state.stats[entry.slot * STAT_WORDS + STAT_UNDERLYING_KEYWORDS] |=
            row[SUB_GRANTED_KEYWORDS];
        state.stats[entry.slot * STAT_WORDS + STAT_KEYWORDS] |= row[SUB_GRANTED_KEYWORDS];
    }
    object[F_TIME_COUNTERS] = entry.time_counters;
    if (entry.time_counters) {
        trace(header, state.logs, T_COUNTER, entry.slot, object[F_INCARNATION], 0,
            entry.time_counters, entry.time_counters, header[H_BOUNDARY_GROUP], state.tracing);
    }
    clear_entry_transaction_scratch(state, entry.slot);
}

// Generic Aura attachment uses the final prepared copy face. It is untargeted
// and sees only the unchanged battlefield, including when a token would enter.
__device__ bool prepare_effective_entry_attachment(
    const ActionState &state, PreparedPermanentEntry &entry, const EntryAttachment *attachment) {
    int filter = entry.definition[CARD_ENCHANT_FILTER];
    if (!filter) {
        return true;
    }
    if (attachment && attachment->slot) {
        entry.attachment = *attachment;
    } else {
        int *memory = state.turn_objects + entry.slot * TURN_OBJECT_WORDS;
        if (memory[TO_ENTRY_PLAN_LIFETIME] != entry.incarnation + 1) {
            memory[TO_ENTRY_PLAN_LIFETIME] = entry.incarnation + 1;
            memory[TO_ENTRY_PLAN_HOST] = memory[TO_ENTRY_PLAN_HOST_LIFETIME] = 0;
        }
        if (!memory[TO_ENTRY_PLAN_HOST]) {
            int frame =
                state.header[H_MODE] == M_RESOLVE && state.header[H_STACK_COUNT]
                    ? state.stack[(state.header[H_STACK_COUNT] - 1) * FRAME_WORDS + FR_INSTANCE]
                    : 0;
            int host = choose_resolution_object(state,
                OBJECT_CHOICE_FILTER_EFFECTIVE_AURA_ENTRY_HOST, filter, entry.controller, frame);
            if (state.header[H_MODE] == M_OBJECT_CHOICE) {
                state.header[H_CHOICE_SUBJECT] = entry.slot;
                state.header[H_CHOICE_SUBJECT_INCARNATION] = entry.incarnation;
                return false;
            }
            if (host < 0) {
                return false;
            }
            memory[TO_ENTRY_PLAN_HOST] = host ? host : -1;
            memory[TO_ENTRY_PLAN_HOST_LIFETIME] =
                host ? state.objects[host * OBJECT_WORDS + F_INCARNATION] : 0;
        }
        if (memory[TO_ENTRY_PLAN_HOST] < 0) {
            entry.omitted = 1;
            return true;
        }
        entry.attachment = {memory[TO_ENTRY_PLAN_HOST], memory[TO_ENTRY_PLAN_HOST_LIFETIME]};
    }
    int legal = enchant_host_legal(
        state.objects, state.stats, state.slots, entry.slot, entry.attachment.slot, filter);
    if (legal != 1 || !live_source(state.objects, entry.attachment.slot,
                          entry.attachment.incarnation, state.slots)) {
        fail(state.header, legal < 0 ? ERR_UNKNOWN : ERR_STALE);
        return false;
    }
    return true;
}

// Pre-entry consumers use the prepared layer-1 face, while the physical source
// object keeps its actual current zone/printing until commit.
__device__ const int *effective_entry_definition(const ActionState &state, int slot) {
    const int *object = state.objects + slot * OBJECT_WORDS;
    const int *memory = state.turn_objects + slot * TURN_OBJECT_WORDS;
    int definition = object[F_DEFINITION];
    if (entry_copy_stage(memory[TO_ENTRY_COPY_LIFETIME], object[F_INCARNATION]) ==
            ENTRY_COPY_FINAL &&
        memory[TO_ENTRY_COPY_DONOR] > 0) {
        int donor = memory[TO_ENTRY_COPY_DONOR];
        if (!live_source(state.objects, donor, memory[TO_ENTRY_COPY_DONOR_LIFETIME], state.slots)) {
            return nullptr;
        }
        definition = state.objects[donor * OBJECT_WORDS + F_DEFINITION];
    }
    return card_definition(state, definition);
}

// Transaction answers are not gameplay. Clear them on commit, omission,
// resolving-frame completion and the kernel's terminal error boundary.
__device__ void clear_entry_transaction_scratch(const ActionState &state, int selected_slot) {
    for (int slot = selected_slot ? selected_slot : 1;
        slot < (selected_slot ? selected_slot + 1 : state.slots); ++slot) {
        int *memory = state.turn_objects + slot * TURN_OBJECT_WORDS;
        // Global END/error cleanup owns active entry transactions only. Legacy
        // unknown (-1) inactive history is not transaction scratch to normalize.
        int lifetime = state.objects[slot * OBJECT_WORDS + F_INCARNATION];
        bool token_provisional =
            memory[TO_ENTRY_COPY_LIFETIME] == -1 &&
            entry_copy_stage(memory[TO_ENTRY_COPY_LIFETIME], lifetime) == ENTRY_COPY_PROVISIONAL &&
            memory[TO_ENTRY_COPY_DONOR] > 0 && memory[TO_ENTRY_COPY_DONOR_LIFETIME] > 0;
        if (selected_slot || memory[TO_ENTRY_COPY_LIFETIME] > 0 ||
            memory[TO_ENTRY_COPY_LIFETIME] < -1 || token_provisional) {
            memory[TO_ENTRY_COPY_LIFETIME] = memory[TO_ENTRY_COPY_DONOR] =
                memory[TO_ENTRY_COPY_DONOR_LIFETIME] = 0;
        }
        if (selected_slot || memory[TO_ENTRY_PLAN_LIFETIME] > 0) {
            memory[TO_ENTRY_PLAN_LIFETIME] = memory[TO_ENTRY_PLAN_HOST] =
                memory[TO_ENTRY_PLAN_HOST_LIFETIME] = 0;
        }
    }
    if (!selected_slot) {
        state.header[H_ENTRY_PLAN_FRAME] = state.header[H_ENTRY_PLAN_PC] = 0;
    }
}

__device__ bool validate_final_entry_copy(
    const ActionState &state, const PreparedPermanentEntry &entry) {
    const int *physical = card_definition(state, entry.physical_definition);
    if (!physical || !physical[CARD_ENTRY_COPY]) {
        return true;
    }
    const int *memory = state.turn_objects + entry.slot * TURN_OBJECT_WORDS;
    if (entry_copy_stage(memory[TO_ENTRY_COPY_LIFETIME], entry.incarnation) != ENTRY_COPY_FINAL ||
        memory[TO_ENTRY_COPY_DONOR] != entry.donor ||
        memory[TO_ENTRY_COPY_DONOR_LIFETIME] != entry.donor_incarnation) {
        fail(state.header, ERR_STALE);
        return false;
    }
    return true;
}
