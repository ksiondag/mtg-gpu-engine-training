// CR 606: loyalty is a counter cost, independent of tapping or summoning sickness.
__device__ bool validate_loyalty_activation(
    const ActionState &state, int slot, int player, const int *ability, int chosen_x) {
    const int *header = state.header;
    if (!sorcery_timing(header, player)) {
        int permission = header[H_LOYALTY_INSTANT_SUBTYPES0 + player];
        const int *object = state.objects + slot * OBJECT_WORDS;
        const int *stats = state.stats + slot * STAT_WORDS;
        if (!permission || object[F_CONTROLLER] != player) {
            fail(state.header, ERR_COMMAND);
            return false;
        }
        if (stats[STAT_INCARNATION] != object[F_INCARNATION] || stats[STAT_TYPES] < 0 ||
            stats[STAT_SUBTYPES] < 0) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
        if (!(stats[STAT_TYPES] & TYPE_PLANESWALKER) || !(stats[STAT_SUBTYPES] & permission)) {
            fail(state.header, ERR_COMMAND);
            return false;
        }
    }
    const int *history = state.turn_objects + slot * TURN_OBJECT_WORDS;
    int used = history[TO_LOYALTY_USED_TURN];
    if (used == -1 && history[TO_LOYALTY_HISTORY_TURN] == header[H_TURN]) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    if (used == header[H_TURN]) {
        fail(state.header, ERR_COMMAND);
        return false;
    }
    int loyalty = state.objects[slot * OBJECT_WORDS + F_LOYALTY];
    int delta = ability[ACTIVATION_VARIABLE_LOYALTY] ? -chosen_x : ability[ACTIVATION_LOYALTY_COST];
    long long next = (long long)loyalty + delta;
    if (loyalty < 0 || next < 0 || next > 2147483647) {
        fail(state.header, loyalty < 0 ? ERR_UNKNOWN : next < 0 ? ERR_COMMAND : ERR_CAPACITY);
        return false;
    }
    if (ability[ACTIVATION_LOYALTY_MINIMUM]) {
        long long total = 0;
        for (int candidate = 1; candidate < state.slots; ++candidate) {
            const int *object = state.objects + candidate * OBJECT_WORDS;
            if (object[F_ZONE] != Z_BATTLEFIELD ||
                (object[F_CONTROLLER] >= 0 && object[F_CONTROLLER] != player)) {
                continue;
            }
            const int *stats = state.stats + candidate * STAT_WORDS;
            if (stats[STAT_INCARNATION] != object[F_INCARNATION] || stats[STAT_TYPES] < 0) {
                fail(state.header, ERR_UNKNOWN);
                return false;
            }
            if (!(stats[STAT_TYPES] & TYPE_PLANESWALKER)) {
                continue;
            }
            if (stats[STAT_SUBTYPES] >= 0 &&
                !(stats[STAT_SUBTYPES] & ability[ACTIVATION_LOYALTY_SUBTYPE])) {
                continue;
            }
            if (stats[STAT_SUBTYPES] < 0 || object[F_CONTROLLER] < 0) {
                fail(state.header, ERR_UNKNOWN);
                return false;
            }
            if (!(stats[STAT_SUBTYPES] & ability[ACTIVATION_LOYALTY_SUBTYPE])) {
                continue;
            }
            if (object[F_LOYALTY] < 0) {
                fail(state.header, ERR_UNKNOWN);
                return false;
            }
            total += object[F_LOYALTY];
        }
        if (total < ability[ACTIVATION_LOYALTY_MINIMUM]) {
            fail(state.header, ERR_COMMAND);
            return false;
        }
    }
    return true;
}

__device__ void publish_loyalty_change(const ActionState &state, int slot, int amount, int player) {
    if (!amount) {
        return;
    }
    loyalty_change_event(state.events + state.header[H_EVENT_COUNT]++ * EVENT_WORDS, state.header,
        state.objects, slot, amount, player);
}

__device__ void commit_loyalty_activation(
    const ActionState &state, int slot, int player, const int *ability, int chosen_x) {
    state.header[H_LOYALTY_ACTIVATED0 + player] = 1;
    int delta = ability[ACTIVATION_VARIABLE_LOYALTY] ? -chosen_x : ability[ACTIVATION_LOYALTY_COST];
    state.objects[slot * OBJECT_WORDS + F_LOYALTY] += delta;
    int *history = state.turn_objects + slot * TURN_OBJECT_WORDS;
    history[TO_LOYALTY_USED_TURN] = history[TO_LOYALTY_HISTORY_TURN] = state.header[H_TURN];
    publish_loyalty_change(state, slot, delta, player);
    const int *obj = state.objects + slot * OBJECT_WORDS;
    turn_event(state.header, state.events, EV_LOYALTY_ACTIVATED, slot, obj[F_INCARNATION], player,
        obj[F_CREATURE]);
    int *event = state.events + (state.header[H_EVENT_COUNT] - 1) * EVENT_WORDS;
    event[E_ABILITY] = ability[ACTIVATION_ABILITY];
    // A cost-commit fact, not a query of later loyalty or an effect's removal.
    // validate_loyalty_activation established that this entire delta was paid.
    event[E_AMOUNT] = delta < 0 ? -delta : 0;
}
