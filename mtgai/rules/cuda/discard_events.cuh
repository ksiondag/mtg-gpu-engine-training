// Reserve all actual cards in one discard transaction before any payment or move.
__device__ bool preflight_discard_history(const ActionState &state, int player, int count) {
    if (player < 0 || player >= PLAYER_COUNT || count < 0) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    int discarded = state.header[H_CARDS_DISCARDED0 + player];
    if (discarded >= 0 && count > 2147483647 - discarded) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    return true;
}

// Each actual discard retains its per-card occurrence. E_AMOUNT is positive
// only on the first member of each player's explicit discard transaction;
// grouped listeners use POSITIVE_AMOUNT, per-card consumers see every member.
__device__ bool hand_card(const ActionState &state, int slot, int player) {
    return slot > 0 && slot < state.slots &&
           state.objects[slot * OBJECT_WORDS + F_ZONE] == Z_HAND &&
           state.objects[slot * OBJECT_WORDS + F_OWNER] == player;
}

__device__ void publish_discard(const ActionState &state, int slot, int player, int instance) {
    const int *object = state.objects + slot * OBJECT_WORDS;
    turn_event(state.header, state.events, EV_DISCARDED, slot, object[F_INCARNATION], player,
        object[F_CREATURE]);
    int *event = state.events + (state.header[H_EVENT_COUNT] - 1) * EVENT_WORDS;
    event[E_AMOUNT] = 1;
    event[E_FROM_ZONE] = Z_HAND;
    event[E_TO_ZONE] = object[F_ZONE];
    int &discarded = state.header[H_CARDS_DISCARDED0 + player];
    if (discarded >= 0) {
        ++discarded; // The entire transaction reserves its increment before movement.
    }
    int remaining = 0;
    for (int other = 1; other < state.slots; ++other) {
        remaining += hand_card(state, other, player);
    }
    trace(state.header, state.logs, T_DISCARD, slot, object[F_INCARNATION], instance, player,
        remaining, state.header[H_BOUNDARY_GROUP], state.tracing);
}

// Caller supplies exactly one completed simultaneous discard transaction.
// Boundary-group IDs alone never merge unrelated discard instructions.
__device__ void publish_discard_group(const ActionState &state, int start, int player) {
    int first = -1, count = 0;
    for (int index = start; index < state.header[H_EVENT_COUNT]; ++index) {
        int *event = state.events + index * EVENT_WORDS;
        if (event[E_KIND] == EV_DISCARDED && event[E_PLAYER] == player) {
            if (first < 0) {
                first = index;
            }
            event[E_AMOUNT] = 0;
            ++count;
        }
    }
    if (first >= 0) {
        state.events[first * EVENT_WORDS + E_AMOUNT] = count;
    }
}
