// Draw planning/disclosure and movement are shared by turn actions and effects.
// Staging also preflights newly identified cards' latent source subscriptions.
struct DrawPlan {
    int player;
    int top;
    int count;
    int definition;
    int creature;
    bool observed;
    unsigned int bank_survivors;
};

// A fresh physical-card draw discloses its ordinary face, including during
// opening deals. Retain an already known different printed identity: current
// copiable-face observations never rewrite that independent base fact.
__device__ void commit_draw_disclosure(int *object, int definition, int creature) {
    if (definition <= 0) {
        return;
    }
    object[F_DEFINITION] = definition;
    object[F_CREATURE] = creature;
    if (object[F_PRINTED_DEFINITION] < 0 && object[F_TOKEN] == 0 && object[F_SPELL_COPY] == 0) {
        object[F_PRINTED_DEFINITION] = definition;
        object[F_PRINTED_CREATURE] = creature;
    }
}

__device__ bool prepare_draw_plan(const ActionState &state, int player, DrawPlan &plan) {
    int *header = state.header;
    const int *objects = state.objects, *turn_objects = state.turn_objects;
    const int *observations = state.draw_observations;
    int slots = state.slots;
    if (player < 0 || player >= PLAYER_COUNT) {
        fail(header, ERR_COMMAND);
        return false;
    }
    LibraryView library;
    if (!inspect_library_banks(state, player, library)) {
        return false;
    }
    int top = library.top, count = library.count;
    if (!count) {
        plan = {player, 0, 0, -1, -1, false, 0};
        return true;
    }
    bool observed = header[H_DRAW_INDEX] < header[H_DRAW_COUNT];
    if (!top && !observed) {
        return false; // Unknown top: only this game's input stream waits for a fact.
    }
    int definition = -1, creature = -1;
    if (observed) {
        const int *input = observations + header[H_DRAW_INDEX] * DRAW_OBSERVATION_WORDS;
        int slot = input[DRAW_OBS_SLOT];
        if (slot <= 0 || slot >= slots || (top && top != slot) ||
            !source_in_zone(objects, slot, input[DRAW_OBS_INCARNATION], slots, Z_LIBRARY) ||
            objects[slot * OBJECT_WORDS + F_OWNER] != player ||
            (!library_banks_active(header, player) &&
                !library_position_allowed(turn_objects + slot * TURN_OBJECT_WORDS, 0, count))) {
            fail(header, ERR_STALE);
            return false;
        }
        definition = input[DRAW_OBS_DEFINITION];
        creature = input[DRAW_OBS_CREATURE];
        if (!((definition == -1 && creature == -1) ||
                (definition > 0 && (creature == 0 || creature == 1))) ||
            (definition > 0 && header[H_VIEWER] >= 0 && header[H_VIEWER] != player &&
                objects[slot * OBJECT_WORDS + F_DEFINITION] < 0) ||
            (definition > 0 && objects[slot * OBJECT_WORDS + F_DEFINITION] > 0 &&
                definition != objects[slot * OBJECT_WORDS + F_DEFINITION])) {
            fail(header, ERR_COMMAND);
            return false;
        }
        top = slot;
    }
    unsigned int survivors = 1;
    if (library_banks_active(header, player)
            ? !preflight_library_banks(state, player, &top, 0, 1, survivors)
            : !preflight_library_positions(state, player, &top, 0, 1)) {
        return false;
    }
    if (objects[top * OBJECT_WORDS + F_INCARNATION] == 2147483647) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    plan = {player, top, count, definition, creature, observed, survivors};
    return true;
}

__device__ bool draw_card_for(const ActionState &state, int player, int continuation) {
    DrawPlan plan;
    if (!prepare_draw_plan(state, player, plan)) {
        return false;
    }
    int *header = state.header;
    bool resolution_draw =
        continuation == CONT_RESOLVE_EFFECT && header[H_STACK_COUNT] > 0 &&
        state.stack[(header[H_STACK_COUNT] - 1) * FRAME_WORDS + FR_CONTROLLER] == player;
    if (!plan.count) {
        header[H_FAILED_DRAW] |= 1 << player;
        if (continuation != CONT_RESOLVE_EFFECT) {
            header[H_MODE] = M_STABILIZE;
        }
        return true;
    }
    int top = plan.top, count = plan.count, definition = plan.definition, creature = plan.creature;
    bool observed = plan.observed;
    int *objects = state.objects, *turn_objects = state.turn_objects, *events = state.events;
    int *logs = state.logs;
    int slots = state.slots;
    bool tracing = state.tracing;
    int revealed = definition > 0 ? definition : objects[top * OBJECT_WORDS + F_DEFINITION];
    if (required_subscriptions(state, top, revealed) >
        SUBSCRIPTIONS - header[H_SUBSCRIPTION_COUNT]) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    if (header[H_CARDS_DRAWN0 + player] == 2147483647 ||
        header[H_GAMEPLAY_DRAWN0 + player] == 2147483647 ||
        (resolution_draw && header[H_RESOLUTION_DRAWN] == 2147483647)) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    if (state.tracing && (header[H_TRACE_COUNT] < 0 || header[H_TRACE_COUNT] > TRACES - 2)) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    begin_turn_events(header, continuation);
    move_object(header, objects, events, top, Z_HAND, header[H_BOUNDARY_GROUP], logs, tracing);
    events[E_TURN_STEP] = header[H_TURN_STEP];
    events[E_TURN] = header[H_TURN];
    int *obj = objects + top * OBJECT_WORDS;
    commit_draw_disclosure(obj, definition, creature);
    // Both occurrences describe the same draw-time disclosure. An opaque
    // opponent card remains unknown in both events.
    events[E_CREATURE] = obj[F_CREATURE];
    if (library_banks_active(header, player)) {
        commit_library_bank_removal(state, player, top, 0, count, plan.bank_survivors);
    } else {
        remove_library_top(objects, turn_objects, slots, player, top);
    }
    header[H_DRAW_INDEX] += observed;
    if (header[H_CARDS_DRAWN0 + player] >= 0) {
        ++header[H_CARDS_DRAWN0 + player];
    }
    if (header[H_GAMEPLAY_DRAWN0 + player] >= 0) {
        ++header[H_GAMEPLAY_DRAWN0 + player];
    }
    // Count the committed draw, never its request, disclosure attempt, or turn total.
    if (resolution_draw) {
        ++header[H_RESOLUTION_DRAWN];
    }
    turn_event(header, events, EV_CARD_DRAWN, top, obj[F_INCARNATION], player, obj[F_CREATURE]);
    trace(header, logs, T_DRAW, top, obj[F_INCARNATION], 0, player, count - 1,
        header[H_BOUNDARY_GROUP], tracing);
    if (header[H_MODE] != M_ERROR) {
        header[H_MODE] = M_MATCH;
    }
    bind_source_abilities(state, top);
    return header[H_MODE] != M_ERROR;
}
