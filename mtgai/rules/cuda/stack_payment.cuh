// Shared "counter that spell or ability unless its controller pays" service.
// A frame instance is a stack-object identity, independent of its card source.
__device__ int related_stack_index(const ActionState &state) {
    int top = state.header[H_STACK_COUNT] - 1;
    int instance = state.stack[top * FRAME_WORDS + FR_RELATED_STACK_INSTANCE];
    return stack_instance_index(state.stack, top, instance);
}

__device__ bool request_unless_payment(
    const ActionState &state, int amount, int original_opponent) {
    int *header = state.header;
    int *frame = state.stack + (header[H_STACK_COUNT] - 1) * FRAME_WORDS;
    if (amount == (-2147483647 - 1) || (original_opponent != 0 && original_opponent != 1) ||
        frame[FR_RELATED_STACK_INSTANCE] <= 0) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    int index = related_stack_index(state);
    if (index < 0) {
        return true; // The referenced stack object has already gone away.
    }
    // Ward fixes "that player" at targeting time. In two-player games the
    // opponent of the captured Ward controller is exactly that original actor.
    int player = original_opponent ? 1 - frame[FR_CONTROLLER]
                                   : state.stack[index * FRAME_WORDS + FR_CONTROLLER];
    if (player < 0 || player >= PLAYER_COUNT) {
        fail(header, ERR_UNKNOWN);
        return false;
    }
    header[H_PAYMENT_AMOUNT] = amount;
    header[H_PAYMENT_PLAYER] = player;
    header[H_MODE] = M_UNLESS_PAYMENT;
    return false;
}

// Simultaneous selected costs use the maintained movement capture/commit
// services: every departure LKI and replacement destination belongs to the same
// old world. No selected permanent moves until the complete group is staged.
__device__ void commit_sacrifice_group(const ActionState &state, const int *payments, int start,
    int count, int player, int ability, int instance) {
    for (int selected = 0; selected < count; ++selected) {
        int slot = payments[(start + selected) * PAYMENT_SOURCE_WORDS + PAY_SLOT];
        if (!retain_departing_source(*state.source_info, slot)) {
            return;
        }
    }
    int first = state.header[H_EVENT_COUNT];
    for (int selected = 0; selected < count; ++selected) {
        int slot = payments[(start + selected) * PAYMENT_SOURCE_WORDS + PAY_SLOT];
        const int *object = state.objects + slot * OBJECT_WORDS;
        turn_event(state.header, state.events, EV_SACRIFICED, slot, object[F_INCARNATION], player,
            object[F_CREATURE]);
        int *sacrificed = state.events + (state.header[H_EVENT_COUNT] - 1) * EVENT_WORDS;
        int *movement = state.events + state.header[H_EVENT_COUNT]++ * EVENT_WORDS;
        capture_zone_movement(state.header, movement, object, slot, Z_GRAVEYARD,
            state.header[H_BOUNDARY_GROUP], state.source_info);
        movement[E_TURN_STEP] = state.header[H_TURN_STEP];
        movement[E_TURN] = state.header[H_TURN];
        sacrificed[E_FROM_ZONE] = Z_BATTLEFIELD;
        sacrificed[E_TO_ZONE] = movement[E_TO_ZONE];
        sacrificed[E_ABILITY] = ability;
        trace(state.header, state.logs, T_SACRIFICE, slot, object[F_INCARNATION], instance, ability,
            0, state.header[H_BOUNDARY_GROUP], state.tracing);
    }
    for (int selected = 0; selected < count; ++selected) {
        commit_zone_movement(state.header, state.objects,
            state.events + (first + 2 * selected + 1) * EVENT_WORDS, state.logs, state.tracing);
    }
}

// Inherent spell prevention changes a counter attempt, never target legality.
// Abilities have no inherent spell contract; unknown/unadmitted definitions keep
// their existing behavior. This guard is shared by direct and unless-payment paths.
__device__ bool spell_counter_prevented(const ActionState &state, int index) {
    const int *frame = state.stack + index * FRAME_WORDS;
    if (!frame[FR_SPELL] || !source_in_zone(state.objects, frame[FR_SOURCE], frame[FR_INCARNATION],
                                state.slots, Z_STACK)) {
        return false;
    }
    const int *definition =
        card_definition(state, state.objects[frame[FR_SOURCE] * OBJECT_WORDS + F_DEFINITION]);
    if (definition && definition[CARD_INHERENT_UNCOUNTERABLE]) {
        return true;
    }
    for (int row = 0; row < EFFECTS; ++row) {
        const int *effect = state.effects + row * EFFECT_WORDS;
        if (effect[FX_ACTIVE] && effect[FX_KIND] == FX_KIND_PROTECTED_STACK_SPELL &&
            effect[FX_TARGET] == frame[FR_SOURCE] &&
            effect[FX_INCARNATION] == frame[FR_INCARNATION] &&
            effect[FX_POWER] == frame[FR_INSTANCE]) {
            return true;
        }
    }
    return false;
}

__device__ void counter_stack_object(const ActionState &state, int index) {
    if (spell_counter_prevented(state, index)) {
        return;
    }
    int *header = state.header;
    int *frame = state.stack + index * FRAME_WORDS;
    int source = frame[FR_SOURCE], incarnation = frame[FR_INCARNATION];
    bool spell = frame[FR_SPELL];
    trace(header, state.logs, T_STACK_COUNTERED, source, incarnation,
        state.stack[(header[H_STACK_COUNT] - 1) * FRAME_WORDS + FR_INSTANCE], frame[FR_INSTANCE],
        spell, header[H_BOUNDARY_GROUP], state.tracing);
    if (spell) {
        preserve_departing_spell(*state.source_info, state.spell_copy_snapshots, frame);
        move_object(header, state.objects, state.events, source, Z_GRAVEYARD,
            header[H_BOUNDARY_GROUP], state.logs, state.tracing, state.source_info);
        state.events[E_TURN_STEP] = header[H_TURN_STEP];
        state.events[E_TURN] = header[H_TURN];
    }
    // A countered delayed trigger releases only its own inert membership rows.
    // The repeating listener and other already-created frames remain independent.
    for (int row = 0; row < EFFECTS; ++row) {
        int *receipt = state.effects + row * EFFECT_WORDS;
        if (receipt[FX_ACTIVE] && receipt[FX_KIND] == FX_KIND_PENDING_ATTACK_RECIPIENT &&
            receipt[FX_POWER] == frame[FR_INSTANCE]) {
            receipt[FX_ACTIVE] = 0;
        }
    }
    // Keep the resolving frame and every other stack object's relative order.
    for (int row = index; row + 1 < header[H_STACK_COUNT]; ++row) {
        for (int word = 0; word < FRAME_WORDS; ++word) {
            state.stack[row * FRAME_WORDS + word] = state.stack[(row + 1) * FRAME_WORDS + word];
        }
    }
    state.stack[(header[H_STACK_COUNT] - 1) * FRAME_WORDS + FR_VALID] = 0;
    --header[H_STACK_COUNT];
}

// Exact member guards shared by atomic group preflight and readonly options.
__device__ bool preflight_unless_sacrifice_member(
    const ActionState &state, const int *row, int player) {
    int *header = state.header;
    int slot = row[PAY_SLOT], incarnation = row[PAY_INCARNATION];
    if (!live_source(state.objects, slot, incarnation, state.slots)) {
        fail(header, ERR_STALE);
        return false;
    }
    const int *object = state.objects + slot * OBJECT_WORDS;
    const int *stats = state.stats + slot * STAT_WORDS;
    if (object[F_TOKEN] < 0 || object[F_CREATURE] < 0 || stats[STAT_INCARNATION] != incarnation ||
        stats[STAT_TYPES] < 0) {
        fail(header, ERR_UNKNOWN);
        return false;
    }
    if (incarnation == 2147483647 || (object[F_TOKEN] == 1 && incarnation == 2147483646)) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    int permanent = TYPE_ARTIFACT | TYPE_CREATURE | TYPE_ENCHANTMENT | TYPE_LAND |
                    TYPE_PLANESWALKER | TYPE_BATTLE;
    if (object[F_TOKEN] > 1 || object[F_CREATURE] > 1 || !(stats[STAT_TYPES] & permanent)) {
        fail(header, ERR_COMMAND);
        return false;
    }
    if (object[F_CONTROLLER] != player || object[F_OWNER] < 0 || object[F_OWNER] >= PLAYER_COUNT ||
        row[PAY_ABILITY] || row[PAY_MANA_CHOICE]) {
        fail(header, object[F_CONTROLLER] < 0 || object[F_OWNER] < 0 ? ERR_UNKNOWN : ERR_COMMAND);
        return false;
    }
    return true;
}

__device__ bool preflight_unless_payment(const ActionState &state, const int *command,
    const int *requests, const int *payments, int payment_capacity, UnlessPaymentPlan &plan) {
    int *header = state.header;
    if ((header[H_MODE] != M_UNLESS_PAYMENT && header[H_MODE] != M_ACTION_OBSERVATION) ||
        header[H_STACK_COUNT] < 2 || command[UNLESS_CMD_PLAYER] != header[H_PAYMENT_PLAYER]) {
        fail(header, ERR_COMMAND);
        return false;
    }
    int index = related_stack_index(state);
    if (index < 0) {
        fail(header, ERR_STALE);
        return false;
    }
    const int *original = state.stack + index * FRAME_WORDS;
    int source = original[FR_SOURCE], incarnation = original[FR_INCARNATION];
    int instance = original[FR_INSTANCE], player = header[H_PAYMENT_PLAYER];
    bool discard = header[H_PAYMENT_AMOUNT] == -1;
    int sacrifice_count = header[H_PAYMENT_AMOUNT] < -1
                              ? -header[H_PAYMENT_AMOUNT] - UNLESS_COST_SACRIFICE_OFFSET
                              : 0;
    int sacrifice_start = 0, sacrifice_facts = 0;
    DiscardPlan discard_plan = {};
    int request_index = command[UNLESS_CMD_REQUEST], events = 0;
    const int *request = nullptr;
    if (request_index != -1) {
        if (request_index < 0 || request_index >= header[H_ANNOUNCEMENT_COUNT]) {
            fail(header, ERR_COMMAND);
            return false;
        }
        request = requests + request_index * ANNOUNCEMENT_WORDS;
        if (request[ANN_KIND] != ANN_KIND_PAY_COST || request[ANN_SLOT] != source ||
            request[ANN_INCARNATION] != incarnation) {
            fail(header, ERR_COMMAND);
            return false;
        }
        if (discard || sacrifice_count) {
            bool mana = request[ANN_PLAN_COUNT] != 0;
            for (int color = 0; color < MANA_TYPE_COUNT; ++color) {
                mana |= request[ANN_WHITE + color] != 0;
            }
            if (mana) {
                fail(header, ERR_COMMAND);
                return false;
            }
        }
        sacrifice_start = request[ANN_SACRIFICE_START];
        if (sacrifice_count) {
            if (request[ANN_SACRIFICE_COUNT] != sacrifice_count || sacrifice_start < 0 ||
                sacrifice_start > payment_capacity ||
                sacrifice_count > payment_capacity - sacrifice_start ||
                sacrifice_count > EVENTS / 2 || request[ANN_DISCARD_SLOT] ||
                request[ANN_SACRIFICE_SLOT] || request[ANN_RESTRICTED_COUNT]) {
                fail(header, ERR_COMMAND);
                return false;
            }
            for (int selected = 0; selected < sacrifice_count; ++selected) {
                const int *row = payments + (sacrifice_start + selected) * PAYMENT_SOURCE_WORDS;
                int slot = row[PAY_SLOT];
                if (!preflight_unless_sacrifice_member(state, row, player)) {
                    return false;
                }
                const int *object = state.objects + slot * OBJECT_WORDS;
                for (int previous = 0; previous < selected; ++previous) {
                    if (payments[(sacrifice_start + previous) * PAYMENT_SOURCE_WORDS + PAY_SLOT] ==
                        slot) {
                        fail(header, ERR_COMMAND);
                        return false;
                    }
                }
                if (!validate_zone_movement(header, object, Z_GRAVEYARD, state.source_info)) {
                    return false;
                }
                sacrifice_facts += required_departure_facts(*state.source_info, slot);
            }
            if (!preflight_source_fact_space(*state.source_info, sacrifice_facts)) {
                return false;
            }
        } else if (request[ANN_SACRIFICE_START] || request[ANN_SACRIFICE_COUNT]) {
            fail(header, ERR_COMMAND);
            return false;
        }
        int colored[MANA_TYPE_COUNT] = {};
        ManaCostView cost = {
            discard || sacrifice_count ? 0 : header[H_PAYMENT_AMOUNT], colored, 0, 0};
        if (!validate_payment(state, request, player, payments, payment_capacity, cost, events) ||
            !validate_selected_discard_cost(
                state, discard ? 1 : 0, request, player, events, discard_plan)) {
            return false;
        }
        events += 2 * sacrifice_count;
        if (discard) {
            if (!preflight_discard_history(state, player, 1)) {
                return false;
            }
            events += 2; // Movement plus the shared discarded event.
        }
    } else if (original[FR_SPELL] && !spell_counter_prevented(state, index)) {
        if (!source_in_zone(state.objects, source, incarnation, state.slots, Z_STACK)) {
            fail(header, ERR_STALE);
            return false;
        }
        if (state.objects[source * OBJECT_WORDS + F_OWNER] < 0) {
            fail(header, ERR_UNKNOWN);
            return false;
        }
        if (incarnation == 2147483647) {
            fail(header, ERR_CAPACITY);
            return false;
        }
        events = 1;
    }
    if (events > EVENTS || header[H_BOUNDARY_GROUP] == 2147483647 ||
        (state.tracing && 2 * sacrifice_count + 1 > TRACES - header[H_TRACE_COUNT])) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    plan.index = index;
    plan.events = events;
    plan.request = request;
    plan.discard = discard;
    plan.discard_plan = discard_plan;
    plan.sacrifice_start = sacrifice_start;
    plan.sacrifice_count = sacrifice_count;
    return true;
}

__device__ void apply_unless_payment(const ActionState &state, const int *command,
    const int *requests, const int *payments, int payment_capacity) {
    UnlessPaymentPlan plan = {};
    if (!preflight_unless_payment(state, command, requests, payments, payment_capacity, plan)) {
        return;
    }
    int *header = state.header;
    const int *original = state.stack + plan.index * FRAME_WORDS;
    int source = original[FR_SOURCE], incarnation = original[FR_INCARNATION];
    int instance = original[FR_INSTANCE], player = header[H_PAYMENT_PLAYER];
    const int *request = plan.request;
    bool discard = plan.discard;
    int sacrifice_start = plan.sacrifice_start, sacrifice_count = plan.sacrifice_count;
    DiscardPlan &discard_plan = plan.discard_plan;
    int index = plan.index;
    // All validation precedes taps, spending, frame removal and PC advancement.
    ++header[H_BOUNDARY_GROUP];
    begin_turn_events(header, CONT_RESOLVE_EFFECT);
    int *resolving = state.stack + (header[H_STACK_COUNT] - 1) * FRAME_WORDS;
    trace(header, state.logs, T_PAYMENT_CHOICE, resolving[FR_SOURCE], resolving[FR_INCARNATION],
        resolving[FR_INSTANCE], request ? (discard ? 1 : header[H_PAYMENT_AMOUNT]) : -1, player,
        header[H_BOUNDARY_GROUP], state.tracing);
    ++header[H_PC];
    if (request) {
        commit_payment(state, request, player, payments, source, incarnation, instance);
        if (discard) {
            commit_selected_discard_cost(state, discard_plan, player, instance);
        }
        commit_sacrifice_group(state, payments, sacrifice_start, sacrifice_count, player,
            resolving[FR_ABILITY], resolving[FR_INSTANCE]);
    } else {
        counter_stack_object(state, index);
    }
    header[H_MODE] = header[H_EVENT_COUNT] ? M_MATCH : M_RESOLVE;
}
