// CR 701.3/702.6: the ability's target/control restriction is rechecked by
// effect_begin. Equipment/creature control need not match after attachment.
__device__ bool effect_attach_source_target(const EffectState &state) {
    const int *frame = effect_frame(state);
    int source = frame[FR_SOURCE], target = frame[FR_TARGET];
    if (!live_source(state.objects, source, frame[FR_INCARNATION], state.slots)) {
        return true; // The ability survives, but the old Equipment is gone.
    }
    int *object = state.objects + source * OBJECT_WORDS;
    const int *definition = card_definition(*state.actions, object[F_DEFINITION]);
    if (!definition || !definition[CARD_EQUIPMENT] || source == target || object[F_CREATURE] == 1) {
        return true; // A failed attachment leaves the previous link unchanged.
    }
    if (object[F_CREATURE] < 0 || object[F_ATTACHED] < 0 ||
        !live_source(state.objects, target, frame[FR_TARGET_INCARNATION], state.slots)) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    if (object[F_ATTACHED] == target &&
        object[F_ATTACHED_INCARNATION] == frame[FR_TARGET_INCARNATION]) {
        return true; // Already attached: no new timestamp or occurrence.
    }
    if (!can_allocate_timestamps(state.header, 1)) {
        return false;
    }
    object[F_ATTACHED] = target;
    object[F_ATTACHED_INCARNATION] = frame[FR_TARGET_INCARNATION];
    state.actions->turn_objects[source * TURN_OBJECT_WORDS + TO_ATTACHMENT_TIMESTAMP] =
        ++state.header[H_EFFECT_TIMESTAMP];
    for (int index = 0; index < state.header[H_SUBSCRIPTION_COUNT]; ++index) {
        int *rule = state.actions->subscriptions + index * SUB_WORDS;
        if (rule[SUB_SOURCE] == source) {
            rule[SUB_TIMESTAMP] = state.header[H_EFFECT_TIMESTAMP];
        }
    }
    begin_turn_events(state.header, CONT_RESOLVE_EFFECT);
    turn_event(state.header, state.events, EV_ATTACHED, source, frame[FR_INCARNATION],
        object[F_CONTROLLER], object[F_CREATURE]);
    state.events[E_PLAYER] = frame[FR_CONTROLLER];
    state.events[E_RECIPIENT] = target;
    state.events[E_RECIPIENT_INCARNATION] = frame[FR_TARGET_INCARNATION];
    trace(state.header, state.logs, T_ATTACHMENT, source, frame[FR_INCARNATION], frame[FR_INSTANCE],
        target, frame[FR_TARGET_INCARNATION], state.header[H_BOUNDARY_GROUP], state.tracing);
    if (state.header[H_MODE] != M_ERROR) {
        state.header[H_MODE] = M_MATCH;
    }
    return state.header[H_MODE] != M_ERROR;
}
