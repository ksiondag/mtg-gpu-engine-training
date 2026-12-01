// CR 122/608.2d: one complete multiset is chosen at resolution, then removed
// simultaneously. Seven existing counter fields use two bits each in the
// existing int32 answer; maximum <=3, with no new persistent state.
__device__ bool validate_counter_removal(
    const int *object, int selection, int maximum, int &total) {
    if (selection < 0 || (selection >> 14) || maximum < 0 || maximum > 3) {
        return false;
    }
    total = 0;
    for (int index = 0; index < 7; ++index) {
        int amount = (selection >> (index * 2)) & 3;
        if (object[F_COUNTERS + index] < 0 || amount > object[F_COUNTERS + index]) {
            return false;
        }
        total += amount;
    }
    return total <= maximum;
}

__device__ int preflight_counter_removal_answer(const ActionState &state, const int *command) {
    const int *header = state.header;
    int target = header[H_CHOICE_SUBJECT], total;
    if (command[C_KIND] != CMD_CHOOSE_RESOLUTION ||
        header[H_CHOICE_KIND] != CHOICE_KIND_COUNTER_REMOVAL ||
        !resolution_choice_identity(
            state, command[RESOLUTION_CHOICE_CMD_PLAYER], command[RESOLUTION_CHOICE_CMD_REQUEST])) {
        return ERR_COMMAND;
    }
    if (!live_source(state.objects, target, header[H_CHOICE_SUBJECT_INCARNATION], state.slots)) {
        return ERR_STALE;
    }
    if (!validate_counter_removal(state.objects + target * OBJECT_WORDS,
            command[RESOLUTION_CHOICE_CMD_VALUE], header[H_CHOICE_FILTER], total)) {
        return ERR_COMMAND;
    }
    return 0;
}

__device__ void apply_counter_removal_choice(const ActionState &state, const int *command) {
    int *header = state.header;
    int error = preflight_counter_removal_answer(state, command);
    if (error) {
        fail(header, error);
        return;
    }
    header[H_CHOICE_ANSWER] = command[RESOLUTION_CHOICE_CMD_VALUE];
    ++header[H_COMMAND];
    header[H_MODE] = M_RESOLVE;
}

__device__ bool effect_remove_target_counters_up_to(const EffectState &state, int maximum) {
    int *header = state.header;
    const int *frame = effect_frame(state);
    if (maximum < 0 || maximum > 3) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    int target = frame[FR_TARGET], incarnation = frame[FR_TARGET_INCARNATION];
    if (no_target_selected(frame) ||
        !live_source(state.objects, target, incarnation, state.slots)) {
        return true;
    }
    int *object = state.objects + target * OBJECT_WORDS;
    bool available = false;
    for (int index = 0; index < 7; ++index) {
        if (object[F_COUNTERS + index] < 0) {
            fail(header, ERR_UNKNOWN);
            return false;
        }
        available |= object[F_COUNTERS + index] > 0;
    }
    if (!header[H_CHOICE_KIND]) {
        if (!available || !maximum) {
            return true;
        }
        if (begin_resolution_choice(*state.actions, CHOICE_KIND_COUNTER_REMOVAL,
                frame[FR_CONTROLLER], frame[FR_INSTANCE], target, incarnation)) {
            header[H_CHOICE_FILTER] = maximum;
        }
        return false;
    }
    int total;
    if (header[H_CHOICE_KIND] != CHOICE_KIND_COUNTER_REMOVAL ||
        header[H_CHOICE_FILTER] != maximum || header[H_CHOICE_FRAME] != frame[FR_INSTANCE] ||
        header[H_CHOICE_PLAYER] != frame[FR_CONTROLLER] || header[H_CHOICE_SUBJECT] != target ||
        header[H_CHOICE_SUBJECT_INCARNATION] != incarnation ||
        !validate_counter_removal(object, header[H_CHOICE_ANSWER], maximum, total)) {
        fail(header, ERR_STALE);
        return false;
    }
    int selection = header[H_CHOICE_ANSWER];
    int loyalty = (selection >> (2 * (F_LOYALTY - F_COUNTERS))) & 3;
    int time = (selection >> (2 * (F_TIME_COUNTERS - F_COUNTERS))) & 3;
    bool last_time =
        time && time == object[F_TIME_COUNTERS] && current_has_vanishing(*state.actions, target);
    if (loyalty && (object[F_CREATURE] < 0 || object[F_CONTROLLER] < 0 ||
                       object[F_CONTROLLER] >= PLAYER_COUNT)) {
        fail(header, ERR_UNKNOWN);
        return false;
    }
    if ((loyalty || last_time) && header[H_BOUNDARY_GROUP] == 2147483647) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    int trace_rows = 0;
    for (int index = 0; index < 7; ++index) {
        trace_rows += ((selection >> (index * 2)) & 3) != 0;
    }
    if (state.tracing &&
        (header[H_TRACE_COUNT] < 0 || header[H_TRACE_COUNT] > TRACES - trace_rows)) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    int plus = selection & 3;
    int minus = (selection >> (2 * (F_MINUS_COUNTERS - F_COUNTERS))) & 3;
    if ((plus || minus) && object[F_CREATURE] != 0) {
        const int *stats = state.stats + target * STAT_WORDS;
        if (object[F_CREATURE] < 0 || !current_pt_known(stats) ||
            stats[STAT_INCARNATION] != incarnation) {
            fail(header, ERR_UNKNOWN);
            return false;
        }
        long long power = 0, toughness = 0;
        const ContinuousRulesView rules = {state.effects, state.objects,
            state.actions->subscriptions, header[H_SUBSCRIPTION_COUNT], state.slots, state.stats,
            header[H_ACTIVE],
            {state.actions->definitions, state.actions->definition_count, state.actions->colors,
                state.actions->search_definitions, state.actions->search_definition_count}};
        if (!current_power_toughness(
                header, state.objects, stats, state.effects, target, rules, power, toughness)) {
            return false;
        }
        power += minus - plus;
        toughness += minus - plus;
        if (power < -2147483647LL || power > 2147483647LL || toughness < -2147483647LL ||
            toughness > 2147483647LL) {
            fail(header, ERR_CAPACITY);
            return false;
        }
    }
    if (loyalty || last_time) {
        begin_turn_events(header, CONT_RESOLVE_EFFECT);
        ++header[H_BOUNDARY_GROUP];
    }
    for (int index = 0; index < 7; ++index) {
        int amount = (selection >> (index * 2)) & 3;
        if (amount) {
            object[F_COUNTERS + index] -= amount;
            trace(header, state.logs, T_COUNTER, target, incarnation, frame[FR_INSTANCE], -amount,
                object[F_COUNTERS + index], frame[FR_EVENT_GROUP], state.tracing);
        }
    }
    header[H_CHOICE_FILTER] = 0;
    finish_resolution_choice(header);
    if (!effect_target_recalculate(state)) {
        return false;
    }
    if (last_time) {
        turn_event(header, state.events, EV_LAST_TIME_REMOVED, target, incarnation,
            object[F_CONTROLLER], object[F_CREATURE]);
    }
    if (loyalty) {
        publish_loyalty_change(*state.actions, target, -loyalty, frame[FR_CONTROLLER]);
    }
    if (loyalty || last_time) {
        header[H_MODE] = M_MATCH;
    }
    return true;
}

// A source-bound operation remains independent of whether the source later
// loses its ability. The frame lifetime prevents a returned card from being hit.
__device__ bool effect_remove_source_time_counter(const EffectState &state) {
    const int *frame = effect_frame(state);
    int slot = frame[FR_SOURCE], incarnation = frame[FR_INCARNATION];
    if (!live_source(state.objects, slot, incarnation, state.slots)) {
        return true;
    }
    int *object = state.objects + slot * OBJECT_WORDS;
    if (object[F_TIME_COUNTERS] < 0) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    if (!object[F_TIME_COUNTERS]) {
        return true;
    }
    bool last = object[F_TIME_COUNTERS] == 1 && current_has_vanishing(*state.actions, slot);
    if ((last && state.header[H_BOUNDARY_GROUP] == 2147483647) ||
        (state.tracing && state.header[H_TRACE_COUNT] >= TRACES)) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    if (last) {
        begin_turn_events(state.header, CONT_RESOLVE_EFFECT);
        ++state.header[H_BOUNDARY_GROUP];
    }
    --object[F_TIME_COUNTERS];
    trace(state.header, state.logs, T_COUNTER, slot, incarnation, frame[FR_INSTANCE], -1,
        object[F_TIME_COUNTERS], frame[FR_EVENT_GROUP], state.tracing);
    if (last) {
        turn_event(state.header, state.events, EV_LAST_TIME_REMOVED, slot, incarnation,
            object[F_CONTROLLER], object[F_CREATURE]);
        state.header[H_MODE] = M_MATCH;
    }
    return state.header[H_MODE] != M_ERROR;
}
