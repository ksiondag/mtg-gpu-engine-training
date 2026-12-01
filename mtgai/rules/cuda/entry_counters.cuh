// CR 107.3/614.1c/614.12: as-enters counters precede entry and SBA.
// The -1 table policy means X, supplied only by the resolving spell caller.
__device__ bool prepare_entry_counters(
    const ActionState &state, const int *definition, int controller, int &amount, int additional) {
    const int policy = definition[CARD_ENTERS_PLUS_COUNTERS];
    if (policy < -1) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    long long total = (long long)(policy == -1 ? 0 : policy) + additional;
    if (additional < 0 || total > 2147483647) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    amount = int(total);
    if (amount < 0 || (amount && !(definition[CARD_TYPES] & TYPE_CREATURE))) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    if (!replaced_counter_amount(state.header,
            {state.source_info->effects, state.objects, state.subscriptions,
                state.header[H_SUBSCRIPTION_COUNT], state.slots, state.stats},
            int((definition[CARD_TYPES] & TYPE_CREATURE) != 0), controller, F_COUNTERS, amount,
            amount)) {
        return false;
    }
    long long power = (long long)definition[CARD_POWER] + amount;
    long long toughness = (long long)definition[CARD_TOUGHNESS] + amount;
    if (amount && (power < -2147483647LL || power > 2147483647LL || toughness < -2147483647LL ||
                      toughness > 2147483647LL)) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    return true;
}

__device__ bool validate_entry_counters(
    const ActionState &state, const int *definition, int controller) {
    int amount = 0;
    return prepare_entry_counters(state, definition, controller, amount);
}

__device__ void initialize_entry_counters(
    const ActionState &state, int slot, const int *definition, int prepared_amount) {
    const int fixed = definition[CARD_ENTERS_PLUS_COUNTERS];
    int amount = prepared_amount >= 0 ? prepared_amount : (fixed == -1 ? 0 : fixed);
    if (!amount) {
        return;
    }
    int *obj = state.objects + slot * OBJECT_WORDS;
    if (prepared_amount < 0 &&
        !replaced_counter_amount(state.header,
            {state.source_info->effects, state.objects, state.subscriptions,
                state.header[H_SUBSCRIPTION_COUNT], state.slots, state.stats},
            obj[F_CREATURE], obj[F_CONTROLLER], F_COUNTERS, amount, amount)) {
        return;
    }
    obj[F_COUNTERS] = amount; // The new lifetime has no previous counters.
    int *stats = state.stats + slot * STAT_WORDS;
    long long power = 0, toughness = 0;
    if (!current_power_toughness(state.header, state.objects, stats, state.source_info->effects,
            slot,
            {state.source_info->effects, state.objects, state.subscriptions,
                state.header[H_SUBSCRIPTION_COUNT], state.slots, state.stats,
                state.header[H_ACTIVE],
                {state.definitions, state.definition_count, state.colors, state.search_definitions,
                    state.search_definition_count}},
            power, toughness)) {
        return;
    }
    stats[STAT_POWER] = int(power);
    stats[STAT_TOUGHNESS] = int(toughness);
    trace(state.header, state.logs, T_COUNTER, slot, obj[F_INCARNATION], 0, amount, amount,
        state.header[H_BOUNDARY_GROUP], state.tracing);
}
