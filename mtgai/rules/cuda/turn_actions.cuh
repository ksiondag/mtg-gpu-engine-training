// Ordinary untap, draw and cleanup-discard services. Observation inputs are
// reconstruction facts, separate from player commands and legal choices.
// The admitted profile excludes phasing, day/night and draw/discard replacements.
__device__ void turn_event(
    int *header, int *events, int kind, int slot, int incarnation, int controller, int creature) {
    int *event = events + header[H_EVENT_COUNT]++ * EVENT_WORDS;
    for (int word = 0; word < EVENT_WORDS; ++word) {
        event[word] = 0;
    }
    event[E_KIND] = kind;
    event[E_SUBJECT] = slot;
    event[E_INCARNATION] = incarnation;
    event[E_CONTROLLER] = controller;
    event[E_PLAYER] = controller;
    event[E_CREATURE] = creature;
    event[E_TURN_STEP] = header[H_TURN_STEP];
    event[E_TURN] = header[H_TURN];
    event[E_GROUP] = header[H_BOUNDARY_GROUP];
}

__device__ void begin_turn_events(int *header, int continuation) {
    header[H_EVENT_COUNT] = 0;
    header[H_EVENT] = 0;
    header[H_SCAN] = 0;
    header[H_CONTINUATION] = continuation;
}

// Commit a validated change. The caller owns eligibility, event capacity and
// simultaneous-action boundaries; untapping never changes combat membership.
__device__ void commit_untap(
    int *header, int *objects, int *events, int slot, int *logs, bool tracing, int instance) {
    int *object = objects + slot * OBJECT_WORDS;
    object[F_TAPPED] = 0;
    turn_event(header, events, EV_UNTAPPED, slot, object[F_INCARNATION], object[F_CONTROLLER],
        object[F_CREATURE]);
    trace(header, logs, T_UNTAP, slot, object[F_INCARNATION], instance, 0, object[F_CONTROLLER],
        header[H_BOUNDARY_GROUP], tracing);
}

// Source-owned restrictions use the current controller and exact lifetime.
// This is consulted only for the ordinary untap action, never effect untaps.
__device__ inline int controller_step_untap_allowed(const int *effects, const int *header,
    const int *objects, const int *turn_objects, const int *subscriptions, int slot, int slots) {
    if (aura_ability_loss_timestamp(
            objects, subscriptions, header[H_SUBSCRIPTION_COUNT], slot, slots)) {
        return 0;
    }
    const int *object = objects + slot * OBJECT_WORDS;
    for (int index = 0; index < header[H_SUBSCRIPTION_COUNT]; ++index) {
        const int *rule = subscriptions + index * SUB_WORDS;
        if (!ability_loss_timestamp(
                effects, objects, subscriptions, header[H_SUBSCRIPTION_COUNT], slot, slots) &&
            rule[SUB_STATIC_RULE] == STATIC_SELF_SKIP_CONTROLLER_UNTAP && rule[SUB_ENABLED] &&
            rule[SUB_ACTIVE] && rule[SUB_SOURCE] == slot &&
            rule[SUB_INCARNATION] == object[F_INCARNATION] &&
            rule[SUB_DEFINITION] == object[F_DEFINITION] &&
            object[F_CONTROLLER] == header[H_ACTIVE]) {
            return 0;
        }
    }
    return turn_objects[slot * TURN_OBJECT_WORDS + TO_UNTAP_ALLOWED];
}

__device__ void untap_permanents(const int *effects, int *header, int *objects,
    const int *turn_objects, int *events, int slots, int *logs, bool tracing,
    const int *subscriptions) {
    int count = 0;
    // Validate the whole simultaneous action before changing any permanent.
    for (int slot = 1; slot < slots; ++slot) {
        const int *obj = objects + slot * OBJECT_WORDS;
        if (obj[F_ZONE] != Z_BATTLEFIELD || obj[F_CONTROLLER] != header[H_ACTIVE]) {
            continue;
        }
        int allowed = controller_step_untap_allowed(
            effects, header, objects, turn_objects, subscriptions, slot, slots);
        if (obj[F_TAPPED] < 0 || allowed < 0 || allowed > 1) {
            fail(header, ERR_UNKNOWN);
            return;
        }
        if (obj[F_TAPPED] && allowed && obj[F_STUN_COUNTERS] < 0) {
            fail(header, ERR_UNKNOWN);
            return;
        }
        count += obj[F_TAPPED] != 0 && allowed && !obj[F_STUN_COUNTERS];
    }
    if (count > EVENTS) {
        fail(header, ERR_CAPACITY);
        return;
    }
    begin_turn_events(header, CONT_TURN_ACTION);
    for (int slot = 1; slot < slots; ++slot) {
        int *obj = objects + slot * OBJECT_WORDS;
        if (obj[F_ZONE] == Z_BATTLEFIELD && obj[F_CONTROLLER] == header[H_ACTIVE] &&
            obj[F_TAPPED] &&
            controller_step_untap_allowed(
                effects, header, objects, turn_objects, subscriptions, slot, slots)) {
            if (obj[F_STUN_COUNTERS]) {
                --obj[F_STUN_COUNTERS];
                trace(header, logs, T_COUNTER, slot, obj[F_INCARNATION], 0, -1,
                    obj[F_STUN_COUNTERS], header[H_BOUNDARY_GROUP], tracing);
            } else {
                commit_untap(header, objects, events, slot, logs, tracing, 0);
            }
        }
    }
    header[H_UNTAP_DONE] = 1;
    if (header[H_MODE] != M_ERROR) {
        header[H_MODE] = count ? M_MATCH : M_TURN_ACTION;
    }
}
