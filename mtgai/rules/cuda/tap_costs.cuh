// This private consumer reads world damage history; unrelated PT/threshold
// services retain the original shared ContinuousRulesView and interface.
__device__ int current_keyword_mask(const int *stats, const int *effects, int slot, int incarnation,
    const ContinuousRulesView &view, const int *noncombat_damage_received);

// Tap-symbol cost eligibility shared by mana and stack-using abilities.
// CR 302.6 / 602.5a: creature readiness is relevant only to creature sources.
__device__ bool validate_source_tap_eligibility(
    const ActionState &state, int slot, int incarnation, int player) {
    if (!live_source(state.objects, slot, incarnation, state.slots) ||
        state.objects[slot * OBJECT_WORDS + F_CONTROLLER] != player) {
        fail(state.header, ERR_STALE);
        return false;
    }
    const int *object = state.objects + slot * OBJECT_WORDS;
    if (object[F_TAPPED] < 0 || object[F_CREATURE] < 0) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    if (object[F_TAPPED]) {
        fail(state.header, ERR_COMMAND);
        return false;
    }
    if (object[F_CREATURE]) {
        const int *combat = state.combat + slot * COMBAT_WORDS;
        const int *stats = state.stats + slot * STAT_WORDS;
        int keywords = current_keyword_mask(stats, state.source_info->effects, slot, incarnation,
            {state.source_info->effects, state.objects, state.subscriptions,
                state.header[H_SUBSCRIPTION_COUNT], state.slots, state.stats,
                state.header[H_ACTIVE]},
            state.header + H_NONCOMBAT_DAMAGE_RECEIVED0);
        int ready = creature_ready(combat, stats, incarnation, keywords);
        if (ready != 1) {
            fail(state.header, ready < 0 ? ERR_UNKNOWN : ERR_COMMAND);
            return false;
        }
    }
    return true;
}

__device__ void commit_source_tap(const ActionState &state, int slot, int player) {
    int *object = state.objects + slot * OBJECT_WORDS;
    object[F_TAPPED] = 1;
    turn_event(state.header, state.events, EV_TAPPED, slot, object[F_INCARNATION], player,
        object[F_CREATURE]);
}
