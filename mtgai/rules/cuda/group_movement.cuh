// Non-targeted simultaneous zone movement. CR 400.7, 603.10, 608.2c.
// The event buffer is the frozen selection plan: no additional per-game storage.
__device__ int matching_permanent(const EffectState &state, int slot, int types) {
    const int *object = state.objects + slot * OBJECT_WORDS;
    if (object[F_ZONE] != Z_BATTLEFIELD) {
        return 0;
    }
    const int *stats = state.stats + slot * STAT_WORDS;
    if (stats[STAT_INCARNATION] != object[F_INCARNATION] || stats[STAT_TYPES] < 0) {
        return -1;
    }
    return (stats[STAT_TYPES] & types) != 0;
}

__device__ int movable_matching_permanent(const EffectState &state, int slot, int types,
    bool destroy, int excluded_type = 0, int mana_value_bound = 0) {
    int matches = matching_permanent(state, slot, types);
    if (matches <= 0 || !destroy) {
        return matches;
    }
    const int *stats = state.stats + slot * STAT_WORDS;
    int member = 0;
    if (excluded_type) {
        int index = excluded_type - CREATURE_TYPE_ID_FIRST;
        if (index < 0 || index >= CREATURE_TYPE_ID_COUNT) {
            return -1;
        }
        int word = index / CREATURE_TYPE_ID_BITS, bit = index % CREATURE_TYPE_ID_BITS;
        member = (stats[STAT_CREATURE_TYPES_0 + word] & (1 << bit)) ? 1
                 : stats[STAT_CREATURE_TYPES_KNOWN] == 1            ? 0
                                                                    : -1;
        if (member == 1) {
            return 0;
        }
    }
    int indestructible = current_indestructible(stats);
    // A known survivor needs no irrelevant membership/indestructibility fact.
    if (indestructible == 1) {
        return 0;
    }
    if (mana_value_bound) {
        const int *object = state.objects + slot * OBJECT_WORDS;
        PublicCardTypesView definitions = {state.actions->definitions,
            state.actions->definition_count, state.actions->colors,
            state.actions->search_definitions, state.actions->search_definition_count};
        int value = graveyard_card_mana_value(object, stats, definitions);
        if (value < 0) {
            return -1;
        }
        // Zero means any MV; +N means <= N-1; -N means >= N-1.
        // Widen before negating so every int operand decodes without overflow.
        long long bound = mana_value_bound;
        if (bound > 0 ? value > bound - 1 : value < -bound - 1) {
            return 0;
        }
    }
    return member < 0 || indestructible < 0 ? -1 : 1;
}

__device__ bool move_matching_permanents(const EffectState &state, int types, int destination,
    bool destroy, int excluded_type = 0, int mana_value_bound = 0) {
    int *header = state.header;
    int allowed_types = destroy ? TYPE_CREATURE | TYPE_ARTIFACT | TYPE_ENCHANTMENT : TYPE_CREATURE;
    if (types <= 0 || (types & ~allowed_types) ||
        (destroy ? destination != Z_GRAVEYARD : destination != Z_EXILE)) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    const SourceInfoState &source_info = *state.actions->source_info;
    int count = 0, needed_facts = 0;
    // Validate the entire action before publishing events or changing objects.
    for (int slot = 1; slot < state.slots; ++slot) {
        int matches = movable_matching_permanent(
            state, slot, types, destroy, excluded_type, mana_value_bound);
        const int *object = state.objects + slot * OBJECT_WORDS;
        if (matches < 0 || (matches && (object[F_OWNER] < 0 || object[F_OWNER] >= PLAYER_COUNT ||
                                           object[F_TOKEN] < 0 || object[F_CREATURE] < 0 ||
                                           object[F_CONTROLLER] < 0))) {
            fail(header, ERR_UNKNOWN);
            return false;
        }
        if (!matches) {
            continue;
        }
        if (!validate_zone_movement(header, object, destination, state.actions->source_info)) {
            return false;
        }
        if (object[F_INCARNATION] <= 0 || object[F_INCARNATION] == 2147483647) {
            fail(header, ERR_CAPACITY);
            return false;
        }
        ++count;
        needed_facts += required_departure_facts(source_info, slot);
    }
    if (count > EVENTS || (count && header[H_BOUNDARY_GROUP] == 2147483647)) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    if (!preflight_source_fact_space(source_info, needed_facts)) {
        return false;
    }
    header[H_VALUE] = count;
    if (!count) {
        return true;
    }
    // Capture every old-world source value while every static grant still exists.
    for (int slot = 1; slot < state.slots; ++slot) {
        if (movable_matching_permanent(
                state, slot, types, destroy, excluded_type, mana_value_bound) &&
            !retain_departing_source(source_info, slot)) {
            return false;
        }
    }
    begin_turn_events(header, CONT_RESOLVE_EFFECT);
    ++header[H_BOUNDARY_GROUP];
    for (int slot = 1; slot < state.slots; ++slot) {
        if (movable_matching_permanent(
                state, slot, types, destroy, excluded_type, mana_value_bound)) {
            int *event = state.events + header[H_EVENT_COUNT]++ * EVENT_WORDS;
            capture_zone_movement(header, event, state.objects + slot * OBJECT_WORDS, slot,
                destination, header[H_BOUNDARY_GROUP], &source_info);
            event[E_TURN_STEP] = header[H_TURN_STEP];
            event[E_TURN] = header[H_TURN];
        }
    }
    for (int index = 0; index < count; ++index) {
        commit_zone_movement(
            header, state.objects, state.events + index * EVENT_WORDS, state.logs, state.tracing);
    }
    header[H_MODE] = M_MATCH;
    return true;
}

__device__ bool effect_move_matching_permanents(
    const EffectState &state, int types, int destination) {
    return move_matching_permanents(state, types, destination, false);
}

__device__ bool effect_destroy_matching_permanents(
    const EffectState &state, int types, int mana_value_bound) {
    // Recompute between printed modes after departing static sources. This is
    // characteristics only: no intermediate SBA, trigger placement or priority.
    return effect_target_recalculate(state) &&
           move_matching_permanents(state, types, Z_GRAVEYARD, true, 0, mana_value_bound);
}
