// Shared life-result services. Damage may combine simultaneous losses/gains
// before applying one validated total; occurrence records keep each source's
// positive gain distinct for CR 119.9 and 702.15e.
__device__ inline long long life_after_change(int *header, int player, long long change) {
    if (player < 0 || player >= PLAYER_COUNT || !(header[H_LIFE_KNOWN] & (1 << player))) {
        fail(header, ERR_UNKNOWN);
        return 0;
    }
    long long result = (long long)header[H_LIFE0 + player] + change;
    if (result < -2147483648LL || result > 2147483647LL) {
        fail(header, ERR_CAPACITY);
        return 0;
    }
    return result;
}

__device__ inline bool apply_life_change(int *header, int player, long long change) {
    long long result = life_after_change(header, player, change);
    if (header[H_MODE] == M_ERROR) {
        return false;
    }
    header[H_LIFE0 + player] = (int)result;
    return true;
}

// Validate the complete positive-gain group before any life/damage mutation.
// Unknown roots keep a nonnegative observed lower bound until a native new turn.
__device__ inline bool preflight_life_gain(int *header, int player, long long amount) {
    if (player < 0 || player >= PLAYER_COUNT || amount < 0 || header[H_LIFE_GAINED0 + player] < 0) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    if ((long long)header[H_LIFE_GAINED0 + player] + amount > 2147483647LL) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    return true;
}

__device__ inline bool read_effect_amount(
    int *header, int kind, int player, int &amount, bool &known) {
    if (kind != EFFECT_AMOUNT_LIFE_GAINED_THIS_TURN || player < 0 || player >= PLAYER_COUNT) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    amount = header[H_LIFE_GAINED0 + player];
    known = (header[H_LIFE_GAINED_KNOWN] & (1 << player)) != 0;
    return true;
}

// The caller preflights capacity/amount and commits the complete result group
// before publishing events. A zero gain does not produce an occurrence.
__device__ inline void life_gain_event(int *event, const int *header, int source, int incarnation,
    int player, int creature, int amount) {
    for (int word = 0; word < EVENT_WORDS; ++word) {
        event[word] = 0;
    }
    event[E_KIND] = EV_LIFE_GAINED;
    event[E_SUBJECT] = source;
    event[E_INCARNATION] = incarnation;
    event[E_CONTROLLER] = player;
    event[E_PLAYER] = player;
    event[E_CREATURE] = creature;
    event[E_AMOUNT] = amount;
    event[E_TURN_STEP] = header[H_TURN_STEP];
    event[E_TURN] = header[H_TURN];
    event[E_GROUP] = header[H_BOUNDARY_GROUP];
}
