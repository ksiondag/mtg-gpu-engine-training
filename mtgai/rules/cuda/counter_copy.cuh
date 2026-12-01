// CR 122.8: put the same number of each counter kind; this is not a movement
// of counters from the new graveyard object. Source information owns old LKI.
__device__ bool effect_copy_source_counters_target(const EffectState &state) {
    const int *frame = effect_frame(state);
    if (no_target_selected(frame)) {
        return true;
    }
    int target = frame[FR_TARGET], incarnation = frame[FR_TARGET_INCARNATION];
    if (!live_source(state.objects, target, incarnation, state.slots)) {
        return true;
    }
    const int count = F_FINALITY_COUNTERS - F_COUNTERS + 1;
    int amounts[count];
    int *obj = state.objects + target * OBJECT_WORDS;
    for (int index = 0; index < count; ++index) {
        int field = F_COUNTERS + index;
        if (!read_source_information(*state.actions->source_info, frame[FR_SOURCE],
                frame[FR_INCARNATION], state.slots, field, amounts[index])) {
            return false;
        }
        if (!replaced_counter_amount(state.header,
                {state.effects, state.objects, state.actions->subscriptions,
                    state.header[H_SUBSCRIPTION_COUNT], state.slots},
                obj[F_CREATURE], obj[F_CONTROLLER], field, amounts[index], amounts[index])) {
            return false;
        }
        int amount = amounts[index];
        if (amount < 0 || (amount && obj[field] < 0)) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
        if (amount && obj[field] > 2147483647 - amount) {
            fail(state.header, ERR_CAPACITY);
            return false;
        }
    }
    int *stats = state.stats + target * STAT_WORDS;
    bool changes_stats = amounts[0] || amounts[F_MINUS_COUNTERS - F_COUNTERS];
    long long power = 0, toughness = 0;
    if (changes_stats) {
        if (!current_pt_known(stats) || stats[STAT_INCARNATION] != incarnation) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
        if (!current_power_toughness(state.header, state.objects, stats,
                state.actions->source_info->effects, target,
                {state.effects, state.objects, state.actions->subscriptions,
                    state.header[H_SUBSCRIPTION_COUNT], state.slots, state.stats,
                    state.header[H_ACTIVE],
                    {state.actions->definitions, state.actions->definition_count,
                        state.actions->colors, state.actions->search_definitions,
                        state.actions->search_definition_count}},
                power, toughness)) {
            return false;
        }
        long long delta = (long long)amounts[0] - amounts[F_MINUS_COUNTERS - F_COUNTERS];
        power += delta;
        toughness += delta;
        if (power < -2147483647LL || power > 2147483647LL || toughness < -2147483647LL ||
            toughness > 2147483647LL) {
            fail(state.header, ERR_CAPACITY);
            return false;
        }
    }
    int loyalty = amounts[F_LOYALTY - F_COUNTERS];
    if (loyalty) {
        begin_turn_events(state.header, CONT_RESOLVE_EFFECT);
    }
    // All source/target kinds and arithmetic are checked before any placement.
    for (int index = 0; index < count; ++index) {
        int amount = amounts[index];
        if (!amount) {
            continue;
        }
        int field = F_COUNTERS + index;
        obj[field] += amount;
        trace(state.header, state.logs, T_COUNTER, target, incarnation, frame[FR_INSTANCE], amount,
            obj[field], frame[FR_EVENT_GROUP], state.tracing);
    }
    if (changes_stats) {
        stats[STAT_POWER] = int(power);
        stats[STAT_TOUGHNESS] = int(toughness);
    }
    if (loyalty) {
        publish_loyalty_change(*state.actions, target, loyalty, frame[FR_CONTROLLER]);
        if (state.header[H_MODE] != M_ERROR) {
            state.header[H_MODE] = M_MATCH;
        }
    }
    return state.header[H_MODE] != M_ERROR;
}
