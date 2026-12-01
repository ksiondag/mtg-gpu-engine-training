// Bounded two-player seven-card London opening (CR 103.1, 103.5, 103.8).
// Repeated rounds preserve known card faces and forget only library positions;
// each kept player bottoms one card per actual mulligan before BEGIN.
// Opaque unordered libraries consume event-time observations, never guessed faces.
__device__ int opening_hand_count(const ActionState &state, int player) {
    int count = 0;
    for (int slot = 1; slot < state.slots; ++slot) {
        const int *object = state.objects + slot * OBJECT_WORDS;
        count += object[F_ZONE] == Z_HAND && object[F_OWNER] == player;
    }
    return count;
}

__device__ void opening_next_round(const ActionState &state) {
    int *header = state.header;
    header[H_OPENING_DECLARED] = header[H_OPENING_KEPT];
    header[H_OPENING_MULLIGANS] = 0;
    header[H_OPENING_DECIDER] = (header[H_OPENING_KEPT] & (1 << header[H_ACTIVE]))
                                    ? 1 - header[H_ACTIVE]
                                    : header[H_ACTIVE];
    header[H_OPENING_STAGE] = 2;
}

// A simulated world retains a complete order; an observed world may only know
// some positions. Preflight the whole returning-hand permutation before moving
// anything. Never sample identities/positions into an opaque recorded library.
__device__ bool opening_shuffle_plan(const ActionState &state, int player, int *order, int &count,
    bool &fully_ordered, unsigned int &random) {
    LibraryView library;
    if (!inspect_library(
            state.header, state.objects, state.turn_objects, state.slots, player, library)) {
        return false;
    }
    count = 0;
    fully_ordered = state.header[H_VIEWER] == -1 && !state.header[H_CHANCE_RECORDING];
    for (int slot = 1; slot < state.slots; ++slot) {
        const int *object = state.objects + slot * OBJECT_WORDS;
        if (object[F_OWNER] != player ||
            (object[F_ZONE] != Z_LIBRARY && object[F_ZONE] != Z_HAND)) {
            continue;
        }
        if (count == LIBRARY_SHUFFLE_CAPACITY) {
            fail(state.header, ERR_CAPACITY);
            return false;
        }
        if (object[F_ZONE] == Z_LIBRARY) {
            fully_ordered &= state.turn_objects[slot * TURN_OBJECT_WORDS + TO_LIBRARY_RANK] >= 0;
        }
        order[count++] = slot;
    }
    if (fully_ordered) {
        for (int index = count - 1; index > 0; --index) {
            int other = 0;
            if (!shuffle_below(random, index + 1, other)) {
                fail(state.header, ERR_CAPACITY);
                return false;
            }
            int temporary = order[index];
            order[index] = order[other];
            order[other] = temporary;
        }
    }
    return true;
}

__device__ void opening_finish_declarations(const ActionState &state) {
    int *header = state.header;
    if (header[H_OPENING_DECLARED] != 3) {
        header[H_OPENING_DECIDER] = 1 - header[H_OPENING_DECIDER];
        return;
    }
    if (header[H_OPENING_KEPT] == 3) {
        header[H_OPENING_STAGE] = 4;
        header[H_OPENING_BOTTOM0] = header[H_OPENING_COUNT0];
        header[H_OPENING_BOTTOM1] = header[H_OPENING_COUNT1];
        return;
    }
    // All declarations precede the simultaneous mulligan transaction. Validate
    // every returning lifetime before moving any hand or forgetting order.
    for (int slot = 1; slot < state.slots; ++slot) {
        const int *object = state.objects + slot * OBJECT_WORDS;
        if (object[F_ZONE] == Z_HAND && (header[H_OPENING_MULLIGANS] & (1 << object[F_OWNER])) &&
            object[F_INCARNATION] == 2147483647) {
            fail(header, ERR_CAPACITY);
            return;
        }
    }
    int order[PLAYER_COUNT][LIBRARY_SHUFFLE_CAPACITY];
    int counts[PLAYER_COUNT] = {0, 0};
    bool fully_ordered[PLAYER_COUNT] = {false, false};
    unsigned int random = (unsigned int)header[H_SHUFFLE_RNG];
    for (int player = 0; player < PLAYER_COUNT; ++player) {
        if ((header[H_OPENING_MULLIGANS] & (1 << player)) &&
            !opening_shuffle_plan(
                state, player, order[player], counts[player], fully_ordered[player], random)) {
            return;
        }
    }
    begin_turn_events(header, CONT_PLACE_TRIGGERS);
    for (int slot = 1; slot < state.slots; ++slot) {
        int *object = state.objects + slot * OBJECT_WORDS;
        int owner = object[F_OWNER];
        if (owner < 0 || owner >= PLAYER_COUNT || !(header[H_OPENING_MULLIGANS] & (1 << owner))) {
            continue;
        }
        if (object[F_ZONE] == Z_HAND) {
            move_object(header, state.objects, state.events, slot, Z_LIBRARY,
                header[H_BOUNDARY_GROUP], state.logs, state.tracing);
        }
    }
    for (int player = 0; player < PLAYER_COUNT; ++player) {
        for (int index = 0; index < counts[player]; ++index) {
            int *position = state.turn_objects + order[player][index] * TURN_OBJECT_WORDS;
            position[TO_LIBRARY_RANK] = fully_ordered[player] ? index : -1;
            clear_library_interval(position);
        }
    }
    header[H_SHUFFLE_RNG] = (int)random;
    header[H_OPENING_STAGE] = 3;
    header[H_OPENING_DEAL_PLAYER] = (header[H_OPENING_MULLIGANS] & (1 << header[H_ACTIVE]))
                                        ? header[H_ACTIVE]
                                        : 1 - header[H_ACTIVE];
}

__device__ bool apply_opening(const ActionState &state, const int *command) {
    for (int player = 0; player < PLAYER_COUNT; ++player) {
        if (!require_single_library_bank(state.header, player)) {
            return false;
        }
    }
    int *header = state.header;
    int operation = command[1], player = command[2];
    if (header[H_MODE] != M_OPENING || player < 0 || player >= PLAYER_COUNT) {
        fail(header, ERR_COMMAND);
        return false;
    }
    int stage = header[H_OPENING_STAGE];
    if (operation == OPENING_START_PLAYER) {
        if (stage || player != header[H_OPENING_CHOOSER] || command[3] < 0 || command[3] >= 2) {
            fail(header, ERR_COMMAND);
            return false;
        }
        header[H_ACTIVE] = command[3];
        header[H_PRIORITY] = command[3];
        header[H_OPENING_STAGE] = 1;
        header[H_OPENING_DEAL_PLAYER] = command[3];
    } else if (operation == OPENING_DEAL) {
        if ((stage != 1 && stage != 3) || player != header[H_OPENING_DEAL_PLAYER] ||
            opening_hand_count(state, player) >= 7) {
            fail(header, ERR_COMMAND);
            return false;
        }
        DrawPlan plan;
        if (!prepare_draw_plan(state, player, plan)) {
            return false;
        }
        if (!plan.count) {
            fail(header, ERR_COMMAND);
            return false;
        }
        int revealed = plan.definition > 0 ? plan.definition
                                           : state.objects[plan.top * OBJECT_WORDS + F_DEFINITION];
        if (required_subscriptions(state, plan.top, revealed) >
            SUBSCRIPTIONS - header[H_SUBSCRIPTION_COUNT]) {
            fail(header, ERR_CAPACITY);
            return false;
        }
        begin_turn_events(header, CONT_PLACE_TRIGGERS);
        move_object(header, state.objects, state.events, plan.top, Z_HAND, header[H_BOUNDARY_GROUP],
            state.logs, state.tracing);
        int *object = state.objects + plan.top * OBJECT_WORDS;
        commit_draw_disclosure(object, plan.definition, plan.creature);
        remove_library_top(state.objects, state.turn_objects, state.slots, player, plan.top);
        header[H_DRAW_INDEX] += plan.observed;
        bind_source_abilities(state, plan.top);
        if (header[H_MODE] == M_ERROR) {
            return false;
        }
        if (opening_hand_count(state, player) == 7) {
            if (stage == 1 && player == header[H_ACTIVE]) {
                header[H_OPENING_DEAL_PLAYER] = 1 - player;
            } else if (stage == 3 && (header[H_OPENING_MULLIGANS] & (1 << (1 - player))) &&
                       opening_hand_count(state, 1 - player) < 7) {
                header[H_OPENING_DEAL_PLAYER] = 1 - player;
            } else {
                opening_next_round(state);
            }
        }
    } else if (operation == OPENING_MULLIGAN || operation == OPENING_KEEP) {
        if (stage != 2 || player != header[H_OPENING_DECIDER] ||
            (header[H_OPENING_DECLARED] & (1 << player)) ||
            opening_hand_count(state, player) != 7 ||
            (operation == OPENING_MULLIGAN && header[H_OPENING_COUNT0 + player] >= 7)) {
            fail(header, ERR_COMMAND);
            return false;
        }
        header[H_OPENING_DECLARED] |= 1 << player;
        if (operation == OPENING_KEEP) {
            header[H_OPENING_KEPT] |= 1 << player;
        } else {
            ++header[H_OPENING_COUNT0 + player];
            header[H_OPENING_MULLIGANS] |= 1 << player;
        }
        opening_finish_declarations(state);
    } else if (operation == OPENING_BOTTOM) {
        int slot = command[3], incarnation = command[4];
        LibraryView library;
        if (stage != 4 || header[H_OPENING_BOTTOM0 + player] <= 0 ||
            !source_in_zone(state.objects, slot, incarnation, state.slots, Z_HAND) ||
            state.objects[slot * OBJECT_WORDS + F_OWNER] != player || incarnation == 2147483647 ||
            !inspect_library(
                header, state.objects, state.turn_objects, state.slots, player, library)) {
            fail(header, ERR_COMMAND);
            return false;
        }
        begin_turn_events(header, CONT_PLACE_TRIGGERS);
        move_object(header, state.objects, state.events, slot, Z_LIBRARY, header[H_BOUNDARY_GROUP],
            state.logs, state.tracing);
        state.turn_objects[slot * TURN_OBJECT_WORDS + TO_LIBRARY_RANK] = library.count;
        clear_library_interval(state.turn_objects + slot * TURN_OBJECT_WORDS);
        --header[H_OPENING_BOTTOM0 + player];
    } else if (operation == OPENING_BEGIN) {
        if (stage != 4 || header[H_OPENING_KEPT] != 3 || header[H_OPENING_BOTTOM0] ||
            header[H_OPENING_BOTTOM1] || player != header[H_ACTIVE]) {
            fail(header, ERR_COMMAND);
            return false;
        }
        header[H_OPENING_STAGE] = 5;
        header[H_TURN] = 1;
        header[H_LIFE_GAINED0] = header[H_LIFE_GAINED1] = 0;
        header[H_LIFE_GAINED_KNOWN] = (1 << PLAYER_COUNT) - 1;
        header[H_NONCREATURE_CASTS0] = header[H_NONCREATURE_CASTS1] = 0;
        header[H_SPELL_ACTIVITY0] = header[H_SPELL_ACTIVITY1] = 0;
        header[H_CARDS_DRAWN0] = header[H_CARDS_DRAWN1] = 0;
        header[H_CARDS_DISCARDED0] = header[H_CARDS_DISCARDED1] = 0;
        header[H_LIBRARY_GRAVEYARD_CARDS0] = header[H_LIBRARY_GRAVEYARD_CARDS1] = 0;
        header[H_NONCOMBAT_DAMAGE_RECEIVED0] = header[H_NONCOMBAT_DAMAGE_RECEIVED1] = 0;
        header[H_TURN_STEP] = STEP_UNTAP;
        header[H_TURN_DRIVEN] = 1;
        header[H_TURN_CYCLE] = 1;
        header[H_UNTAP_DONE] = 0;
        header[H_PRIORITY] = header[H_ACTIVE];
        header[H_PASSES] = 0;
        header[H_MODE] = M_TURN_ACTION;
    } else {
        fail(header, ERR_COMMAND);
        return false;
    }
    if (header[H_MODE] == M_ERROR) {
        return false;
    }
    ++header[H_COMMAND];
    return true;
}

// A validated external result ends the live game without executing pending choices.
__device__ void finish_external_result(
    int *header, int loser, int winner, int reason, int *logs, bool tracing) {
    if (loser < 0 || loser >= PLAYER_COUNT || winner < 0 || winner >= PLAYER_COUNT ||
        loser == winner || header[H_MODE] == M_FINISHED || header[H_MODE] == M_ERROR) {
        fail(header, ERR_COMMAND);
        return;
    }
    if (tracing && (header[H_TRACE_COUNT] < 0 || header[H_TRACE_COUNT] >= TRACES)) {
        fail(header, ERR_CAPACITY);
        return;
    }
    header[H_WINNER] = winner;
    header[H_FINISH_REASON] = reason;
    finish_resolution_choice(header);
    header[H_MODE] = M_FINISHED;
    ++header[H_COMMAND];
    trace(header, logs, T_GAME_OVER, 0, 0, 0, header[H_WINNER], 1 << loser,
        header[H_BOUNDARY_GROUP], tracing);
}

// CR 104.3a: preserve the existing concession wire and its validation.
__device__ void apply_concession(int *header, const int *command, int *logs, bool tracing) {
    int player = command[1];
    if (player < 0 || player >= PLAYER_COUNT) {
        fail(header, ERR_COMMAND);
        return;
    }
    finish_external_result(header, player, 1 - player, FINISH_REASON_CONCEDE, logs, tracing);
}

// Reports an observed external clock result; no clock or policy action is modeled.
__device__ void apply_external_timeout(int *header, const int *command, int *logs, bool tracing) {
    if (command[3] != 0 || command[4] != 0) {
        fail(header, ERR_COMMAND);
        return;
    }
    finish_external_result(header, command[1], command[2], FINISH_REASON_TIMEOUT, logs, tracing);
}
