// Empower's token creation and counter addition share one resolution (set notes).
// Event matching may suspend it, but SBA/priority cannot interrupt its stages.
__device__ bool effect_empower(const EffectState &state, int definition, int amount) {
    int *header = state.header;
    int *frame = effect_frame(state);
    const ActionState &actions = *state.actions;
    const int *profile = card_definition(actions, definition);
    if (!profile || profile[CARD_KIND] != CARD_KIND_PLANESWALKER || !profile[CARD_TOKEN] ||
        amount < 0) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    int player = frame[FR_CONTROLLER];
    int slot = choose_resolution_object(actions,
        OBJECT_CHOICE_FILTER_CONTROLLED_PLANESWALKER_TOKEN_SUBTYPE, SUBTYPE_JACE, player,
        frame[FR_INSTANCE]);
    if (slot < 0 || header[H_MODE] == M_OBJECT_CHOICE) {
        return false;
    }
    if (!slot) {
        // Resume this same instruction after token-entry events have matched.
        create_tokens(actions, definition, 1, player, frame[FR_INSTANCE]);
        return false;
    }
    int *obj = state.objects + slot * OBJECT_WORDS;
    if (obj[F_LOYALTY] < 0 || obj[F_LOYALTY] > 2147483647 - amount) {
        fail(header, obj[F_LOYALTY] < 0 ? ERR_UNKNOWN : ERR_CAPACITY);
        return false;
    }
    begin_turn_events(header, CONT_RESOLVE_EFFECT);
    obj[F_LOYALTY] += amount;
    publish_loyalty_change(actions, slot, amount, player);
    if (amount) {
        header[H_MODE] = M_MATCH;
    }
    return header[H_MODE] != M_ERROR;
}

// Frame-local result survives token-entry events and untargeted selection waits.
// No priority/SBA occurs until the complete program reaches END.
__device__ bool effect_empower_excess(const EffectState &state, int definition) {
    int *frame = effect_frame(state);
    if (frame[FR_DAMAGE_RESULT_READY] != 1 || frame[FR_DAMAGE_RESULT_ACTUAL] < 0 ||
        frame[FR_DAMAGE_RESULT_EXCESS] < 0 ||
        frame[FR_DAMAGE_RESULT_EXCESS] > frame[FR_DAMAGE_RESULT_ACTUAL]) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    if (frame[FR_DAMAGE_RESULT_EXCESS] &&
        !effect_empower(state, definition, frame[FR_DAMAGE_RESULT_EXCESS])) {
        return false;
    }
    frame[FR_DAMAGE_RESULT_READY] = 0;
    frame[FR_DAMAGE_RESULT_ACTUAL] = 0;
    frame[FR_DAMAGE_RESULT_EXCESS] = 0;
    return true;
}
