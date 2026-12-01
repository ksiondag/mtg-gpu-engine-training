// CR 608.2d: the affected permanent's owner makes this resolution choice.
// Ranks describe only known absolute positions; no middle order is fabricated.
__device__ bool effect_move_target_owner_library(const EffectState &state) {
    int *header = state.header;
    int *frame = effect_frame(state);
    if (no_target_selected(frame)) {
        return true;
    }
    int slot = frame[FR_TARGET], incarnation = frame[FR_TARGET_INCARNATION];
    if (!source_in_zone(state.objects, slot, incarnation, state.slots, Z_BATTLEFIELD)) {
        fail(header, ERR_STALE);
        return false;
    }
    const int *obj = state.objects + slot * OBJECT_WORDS;
    int owner = obj[F_OWNER];
    if (owner < 0 || owner >= PLAYER_COUNT || obj[F_TOKEN] < 0) {
        fail(header, ERR_UNKNOWN);
        return false;
    }
    LibraryView library;
    if (!inspect_library_banks(*state.actions, owner, library)) {
        return false;
    }
    if (incarnation == 2147483647 || header[H_BOUNDARY_GROUP] == 2147483647 ||
        (state.tracing && (header[H_TRACE_COUNT] < 0 || header[H_TRACE_COUNT] > TRACES - 2))) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    if (!preflight_source_fact_space(*state.actions->source_info,
            required_departure_facts(*state.actions->source_info, slot))) {
        return false;
    }
    if (!header[H_CHOICE_KIND]) {
        begin_resolution_choice(*state.actions, CHOICE_KIND_LIBRARY_PLACEMENT, owner,
            frame[FR_INSTANCE], slot, incarnation);
        return false;
    }
    bool unresolved = header[H_LIBRARY_REPLAY_REQUEST] > 0 &&
                      header[H_LIBRARY_REPLAY_REQUEST] == header[H_CHOICE_REQUEST];
    if (header[H_CHOICE_KIND] != CHOICE_KIND_LIBRARY_PLACEMENT ||
        header[H_CHOICE_PLAYER] != owner || header[H_CHOICE_FRAME] != frame[FR_INSTANCE] ||
        header[H_CHOICE_SUBJECT] != slot || header[H_CHOICE_SUBJECT_INCARNATION] != incarnation ||
        (!unresolved && (header[H_CHOICE_ANSWER] < LIBRARY_PLACEMENT_TOP ||
                            header[H_CHOICE_ANSWER] > LIBRARY_PLACEMENT_BOTTOM))) {
        fail(header, ERR_STALE);
        return false;
    }
    // A token/copy leaving the battlefield will cease. With active worlds its
    // unknown-rank cessation is an unported part of this same operation.
    if ((obj[F_TOKEN] || obj[F_SPELL_COPY]) && library_banks_active(header, owner)) {
        fail(header, ERR_UNSUPPORTED);
        return false;
    }
    if ((unresolved || library_banks_active(header, owner)) &&
        !preflight_library_bank_placement(*state.actions, owner, library.count, unresolved)) {
        return false;
    }
    if (!validate_zone_movement(header, obj, Z_LIBRARY, state.actions->source_info)) {
        return false;
    }
    int placement = header[H_CHOICE_ANSWER];
    begin_turn_events(header, CONT_RESOLVE_EFFECT);
    move_object(header, state.objects, state.events, slot, Z_LIBRARY, header[H_BOUNDARY_GROUP],
        state.logs, state.tracing, state.actions->source_info);
    if (header[H_MODE] == M_ERROR) {
        return false;
    }
    commit_library_bank_placement(
        *state.actions, owner, slot, library.count, placement, unresolved);
    state.events[E_TURN_STEP] = header[H_TURN_STEP];
    state.events[E_TURN] = header[H_TURN];
    trace(header, state.logs, T_LIBRARY_PLACEMENT, slot, incarnation, frame[FR_INSTANCE], placement,
        owner, header[H_BOUNDARY_GROUP], state.tracing);
    // Signed owner+1 retains the actual placement across this event continuation.
    // Zero means no successful placement; positive top, negative bottom.
    frame[FR_LIBRARY_PLACEMENT_RESULT] =
        unresolved ? 0 : (placement == LIBRARY_PLACEMENT_TOP ? 1 : -1) * (owner + 1);
    header[H_LIBRARY_REPLAY_REQUEST] = 0;
    finish_resolution_choice(header);
    // Save the continuation before the new event group suspends resolution.
    ++header[H_PC];
    header[H_MODE] = M_MATCH;
    return false;
}
