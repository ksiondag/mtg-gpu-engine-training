// Private consumer import: do not broadcast this existing query to unrelated
// split objects through the common target API. No signature or layout change.
__device__ int graveyard_card_mana_value(
    const int *object, const int *stats, const PublicCardTypesView &definitions);

// Untargeted choice at resolution. No targeting events or target protections.
// The existing per-game option array stores eligible lifetimes in this mode.
__device__ int controlled_type_choice_member(
    const ActionState &state, int slot, int types, int player) {
    if (slot <= 0 || slot >= state.slots) {
        return 0;
    }
    const int *obj = state.objects + slot * OBJECT_WORDS;
    if (obj[F_ZONE] != Z_BATTLEFIELD || (obj[F_CONTROLLER] >= 0 && obj[F_CONTROLLER] != player)) {
        return 0;
    }
    const int *stats = state.stats + slot * STAT_WORDS;
    if (stats[STAT_INCARNATION] != obj[F_INCARNATION] || stats[STAT_TYPES] < 0) {
        return -1;
    }
    if (!(stats[STAT_TYPES] & types)) {
        return 0;
    }
    return obj[F_CONTROLLER] < 0 ? -1 : 1;
}

__device__ int object_choice_member(
    const ActionState &state, int slot, int filter, int definition, int player) {
    if (filter == OBJECT_CHOICE_FILTER_EFFECTIVE_AURA_ENTRY_HOST) {
        return enchant_host_legal(state.objects, state.stats, state.slots, 0, slot, definition);
    }
    if (filter == OBJECT_CHOICE_FILTER_AURA_ENTRY_HOST) {
        return aura_entry_host(state, definition, slot);
    }
    if (filter == OBJECT_CHOICE_FILTER_OPTIONAL_MILLED_PERMANENT) {
        if (state.header[H_MILLED_FRAME] !=
                state.stack[(state.header[H_STACK_COUNT] - 1) * FRAME_WORDS + FR_INSTANCE] ||
            state.header[H_MILLED_PC] != state.header[H_PC]) {
            return -2;
        }
        if (slot <= 0 || slot >= state.slots || !state.choice_options[slot]) {
            return 0;
        }
        const int *obj = state.objects + slot * OBJECT_WORDS;
        if ((obj[F_ZONE] != Z_GRAVEYARD && obj[F_ZONE] != Z_EXILE &&
                obj[F_ZONE] != Z_BATTLEFIELD) ||
            obj[F_INCARNATION] != state.choice_options[slot] || obj[F_TOKEN] == 1 ||
            obj[F_SPELL_COPY] > 0 || (obj[F_OWNER] >= 0 && obj[F_OWNER] != player)) {
            return 0;
        }
        if (obj[F_TOKEN] != 0 || obj[F_SPELL_COPY] != 0 || obj[F_OWNER] < 0) {
            return -1;
        }
        int types = public_card_types_with_search_metadata(state, slot);
        return types < 0 ? -1
                         : int((types & (TYPE_ARTIFACT | TYPE_CREATURE | TYPE_ENCHANTMENT |
                                            TYPE_LAND | TYPE_PLANESWALKER | TYPE_BATTLE)) != 0);
    }
    if (filter == OBJECT_CHOICE_FILTER_GREATEST_MANA_VALUE_CONTROLLED_TYPE) {
        int member = controlled_type_choice_member(state, slot, definition, player);
        if (member != 1) {
            return member;
        }
        PublicCardTypesView definitions = {state.definitions, state.definition_count, state.colors,
            state.search_definitions, state.search_definition_count};
        int value = graveyard_card_mana_value(
            state.objects + slot * OBJECT_WORDS, state.stats + slot * STAT_WORDS, definitions);
        if (value < 0) {
            return -1;
        }
        bool greater = false;
        for (int other = 1; other < state.slots; ++other) {
            int eligible = controlled_type_choice_member(state, other, definition, player);
            if (eligible < 0) {
                return eligible;
            }
            if (!eligible) {
                continue;
            }
            int compared = graveyard_card_mana_value(state.objects + other * OBJECT_WORDS,
                state.stats + other * STAT_WORDS, definitions);
            if (compared < 0) {
                return -1;
            }
            greater = greater || compared > value;
        }
        return !greater;
    }
    if (filter != OBJECT_CHOICE_FILTER_CONTROLLED_PLANESWALKER_TOKEN_SUBTYPE &&
        filter != OBJECT_CHOICE_FILTER_CONTROLLED_TOKEN_DEFINITION &&
        filter != OBJECT_CHOICE_FILTER_OPTIONAL_CONTROLLED_TYPE &&
        filter != OBJECT_CHOICE_FILTER_MANDATORY_CONTROLLED_TYPE) {
        return -2;
    }
    if (slot <= 0 || slot >= state.slots) {
        return 0;
    }
    const int *obj = state.objects + slot * OBJECT_WORDS;
    if (obj[F_ZONE] != Z_BATTLEFIELD || (obj[F_CONTROLLER] >= 0 && obj[F_CONTROLLER] != player)) {
        return 0;
    }
    if (filter == OBJECT_CHOICE_FILTER_OPTIONAL_CONTROLLED_TYPE ||
        filter == OBJECT_CHOICE_FILTER_MANDATORY_CONTROLLED_TYPE) {
        const int *stats = state.stats + slot * STAT_WORDS;
        if (obj[F_CONTROLLER] < 0 || stats[STAT_INCARNATION] != obj[F_INCARNATION] ||
            stats[STAT_TYPES] < 0) {
            return -1;
        }
        return (stats[STAT_TYPES] & definition) != 0;
    }
    if (filter == OBJECT_CHOICE_FILTER_CONTROLLED_PLANESWALKER_TOKEN_SUBTYPE) {
        if (obj[F_TOKEN] == 0) {
            return 0;
        }
        const int *stats = state.stats + slot * STAT_WORDS;
        if (stats[STAT_INCARNATION] != obj[F_INCARNATION]) {
            return -1;
        }
        // Either known nonmatching characteristic proves exclusion by itself.
        // Unknown unrelated traits/control cannot make that excluded token eligible.
        if ((stats[STAT_TYPES] >= 0 && !(stats[STAT_TYPES] & TYPE_PLANESWALKER)) ||
            (stats[STAT_SUBTYPES] >= 0 && !(stats[STAT_SUBTYPES] & definition))) {
            return 0;
        }
        if (stats[STAT_TYPES] < 0 || stats[STAT_SUBTYPES] < 0 || obj[F_CONTROLLER] < 0 ||
            obj[F_TOKEN] < 0) {
            return -1;
        }
        return (stats[STAT_TYPES] & TYPE_PLANESWALKER) && (stats[STAT_SUBTYPES] & definition);
    }
    if (obj[F_CONTROLLER] != player || obj[F_TOKEN] == 0) {
        return 0;
    }
    if (obj[F_DEFINITION] < 0 || obj[F_TOKEN] < 0) {
        return -1;
    }
    return obj[F_DEFINITION] == definition;
}

// Returns a chosen slot, zero while awaiting a provider, or -1 on failure.
__device__ int choose_resolution_object(
    const ActionState &state, int filter, int definition, int player, int frame) {
    int *header = state.header;
    if (header[H_CHOICE_SLOT]) {
        int slot = header[H_CHOICE_SLOT];
        if (header[H_CHOICE_KIND] != CHOICE_KIND_OBJECT || header[H_CHOICE_FILTER] != filter ||
            header[H_CHOICE_DEFINITION] != definition || header[H_CHOICE_PLAYER] != player ||
            header[H_CHOICE_FRAME] != frame ||
            (slot != -1 && (object_choice_member(state, slot, filter, definition, player) != 1 ||
                               state.objects[slot * OBJECT_WORDS + F_INCARNATION] !=
                                   header[H_CHOICE_INCARNATION])) ||
            (slot == -1 && filter != OBJECT_CHOICE_FILTER_OPTIONAL_CONTROLLED_TYPE &&
                filter != OBJECT_CHOICE_FILTER_OPTIONAL_MILLED_PERMANENT)) {
            fail(header, ERR_STALE);
            return -1;
        }
        header[H_CHOICE_SLOT] = header[H_CHOICE_INCARNATION] = 0;
        header[H_CHOICE_FILTER] = 0;
        finish_resolution_choice(header);
        return slot == -1 ? -2 : slot;
    }
    int count = 0, candidate = 0;
    for (int slot = 1; slot < state.slots; ++slot) {
        int result = object_choice_member(state, slot, filter, definition, player);
        if (result < 0) {
            fail(header, result == -1 ? ERR_UNKNOWN : ERR_UNSUPPORTED);
            return -1;
        }
        state.choice_options[slot] =
            result ? state.objects[slot * OBJECT_WORDS + F_INCARNATION] : 0;
        if (result) {
            ++count;
            candidate = slot;
        }
    }
    if (count == 0 || (count == 1 && filter != OBJECT_CHOICE_FILTER_OPTIONAL_CONTROLLED_TYPE &&
                          filter != OBJECT_CHOICE_FILTER_OPTIONAL_MILLED_PERMANENT &&
                          filter != OBJECT_CHOICE_FILTER_MANDATORY_CONTROLLED_TYPE &&
                          filter != OBJECT_CHOICE_FILTER_GREATEST_MANA_VALUE_CONTROLLED_TYPE)) {
        return candidate;
    }
    if (!begin_resolution_choice(state, CHOICE_KIND_OBJECT, player, frame)) {
        return -1;
    }
    header[H_CHOICE_FILTER] = filter;
    header[H_CHOICE_DEFINITION] = definition;
    header[H_CHOICE_PLAYER] = player;
    header[H_CHOICE_FRAME] = frame;

    return 0;
}

__device__ void apply_object_choice(const ActionState &state, const int *command) {
    int *header = state.header;
    int slot = command[OBJECT_CHOICE_CMD_SLOT];
    bool effective_aura = header[H_CHOICE_FILTER] == OBJECT_CHOICE_FILTER_EFFECTIVE_AURA_ENTRY_HOST;
    int resume = effective_aura ? pending_effective_aura_entry(state) : M_RESOLVE;
    bool identity = effective_aura
                        ? resume && command[OBJECT_CHOICE_CMD_PLAYER] == header[H_CHOICE_PLAYER] &&
                              command[OBJECT_CHOICE_CMD_REQUEST] == header[H_CHOICE_REQUEST]
                        : resolution_choice_identity(state, command[OBJECT_CHOICE_CMD_PLAYER],
                              command[OBJECT_CHOICE_CMD_REQUEST]);
    if (header[H_CHOICE_KIND] != CHOICE_KIND_OBJECT || command[C_KIND] != CMD_CHOOSE_OBJECT ||
        !identity) {
        fail(header, ERR_COMMAND);
        return;
    }
    if (slot == 0 && command[OBJECT_CHOICE_CMD_INCARNATION] == 0 &&
        (header[H_CHOICE_FILTER] == OBJECT_CHOICE_FILTER_OPTIONAL_CONTROLLED_TYPE ||
            header[H_CHOICE_FILTER] == OBJECT_CHOICE_FILTER_OPTIONAL_MILLED_PERMANENT)) {
        header[H_CHOICE_SLOT] = -1;
        header[H_CHOICE_INCARNATION] = 0;
        ++header[H_COMMAND];
        header[H_MODE] = M_RESOLVE;
        return;
    }
    if (slot <= 0 || slot >= state.slots || !state.choice_options[slot] ||
        command[OBJECT_CHOICE_CMD_INCARNATION] != state.choice_options[slot] ||
        state.objects[slot * OBJECT_WORDS + F_INCARNATION] != state.choice_options[slot]) {
        fail(header, ERR_STALE);
        return;
    }
    if (object_choice_member(state, slot, header[H_CHOICE_FILTER], header[H_CHOICE_DEFINITION],
            header[H_CHOICE_PLAYER]) != 1) {
        fail(header, ERR_COMMAND);
        return;
    }
    header[H_CHOICE_SLOT] = slot;
    header[H_CHOICE_INCARNATION] = command[OBJECT_CHOICE_CMD_INCARNATION];
    ++header[H_COMMAND];
    header[H_MODE] = resume;
}

// Current name identity comes from the current copiable definition, including
// printing aliases. A printed identity never overrides an unknown current face.
__device__ int named_graveyard_cost_member(
    const ActionState &state, int slot, int name_key, int player) {
    if (slot <= 0 || slot >= state.slots) {
        return 0;
    }
    const int *object = state.objects + slot * OBJECT_WORDS;
    if (object[F_ZONE] != Z_GRAVEYARD || (object[F_OWNER] >= 0 && object[F_OWNER] != player) ||
        object[F_TOKEN] == 1 || object[F_SPELL_COPY] > 0) {
        return 0;
    }
    int definition = object[F_DEFINITION];
    const int *face = card_definition(state, definition);
    int name = face ? face[CARD_NAME_KEY] : -1;
    if (name < 0) {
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
        if (low < state.search_definition_count) {
            const int *row = state.search_definitions + low * SEARCH_DEFINITION_WORDS;
            if (row[SEARCH_DEF_DEFINITION] == definition) {
                name = row[SEARCH_DEF_NAME_KEY];
            }
        }
    }
    if (name > 0 && name != name_key) {
        return 0;
    }
    if (name <= 0 || object[F_OWNER] < 0 || object[F_TOKEN] != 0 || object[F_SPELL_COPY] != 0) {
        return -1;
    }
    return 1;
}

// Negative option lifetimes are staged selections, never committed movements.
// The existing array and envelope are owned by this game's current frame.
__device__ void apply_named_graveyard_exile_choice(const ActionState &state, const int *command) {
    int *header = state.header;
    if (command[C_KIND] != CMD_CHOOSE_OBJECT ||
        header[H_CHOICE_KIND] != CHOICE_KIND_NAMED_GRAVEYARD_EXILE_COST ||
        !resolution_choice_identity(
            state, command[OBJECT_CHOICE_CMD_PLAYER], command[OBJECT_CHOICE_CMD_REQUEST])) {
        fail(header, ERR_COMMAND);
        return;
    }
    int slot = command[OBJECT_CHOICE_CMD_SLOT];
    if (!slot && !command[OBJECT_CHOICE_CMD_INCARNATION]) {
        header[H_CHOICE_ANSWER] = -2;
    } else {
        if (slot <= 0 || slot >= state.slots || state.choice_options[slot] <= 0 ||
            command[OBJECT_CHOICE_CMD_INCARNATION] != state.choice_options[slot] ||
            state.objects[slot * OBJECT_WORDS + F_INCARNATION] != state.choice_options[slot] ||
            named_graveyard_cost_member(
                state, slot, header[H_CHOICE_DEFINITION], header[H_CHOICE_PLAYER]) != 1) {
            fail(header, ERR_STALE);
            return;
        }
        state.choice_options[slot] = -state.choice_options[slot];
        ++header[H_CHOICE_ANSWER];
    }
    ++header[H_COMMAND];
    header[H_MODE] = M_RESOLVE;
}
