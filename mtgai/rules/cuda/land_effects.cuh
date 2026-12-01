__device__ bool effect_additional_land_play(const EffectState &state, int amount) {
    int *frame = effect_frame(state);
    int player = frame[FR_CONTROLLER];
    if (!grant_land_plays_this_turn(state.header, player, amount)) {
        return false;
    }
    trace(state.header, state.logs, T_LAND_PERMISSION, frame[FR_SOURCE], frame[FR_INCARNATION],
        frame[FR_INSTANCE], player, amount, state.header[H_BOUNDARY_GROUP], state.tracing);
    return state.header[H_MODE] != M_ERROR;
}
