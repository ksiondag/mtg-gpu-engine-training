// Public printed metadata for the current card lifetime, in any public zone.
// Entry effects and permanent-only histories remain separate callers.
__device__ void initialize_printed_characteristics(
    const ActionState &state, int slot, const int *definition) {
    const int *obj = state.objects + slot * OBJECT_WORDS;
    int *stats = state.stats + slot * STAT_WORDS;
    stats[STAT_INCARNATION] = obj[F_INCARNATION];
    stats[STAT_TYPE_LAYER_INCARNATION] = 0;
    stats[STAT_UNDERLYING_POWER] = stats[STAT_POWER] = definition[CARD_POWER];
    stats[STAT_UNDERLYING_TOUGHNESS] = stats[STAT_TOUGHNESS] = definition[CARD_TOUGHNESS];
    stats[STAT_UNDERLYING_KEYWORDS] = stats[STAT_KEYWORDS] = definition[CARD_KEYWORDS];
    stats[STAT_KEYWORDS_KNOWN] = 1;
    stats[STAT_TYPES] = definition[CARD_TYPES];
    stats[STAT_SUBTYPES] = definition[CARD_SUBTYPES];
    stats[STAT_AURA] = int((definition[CARD_SUBTYPES] & SUBTYPE_AURA) != 0);
    stats[STAT_CREATURE_TYPES_KNOWN] = 1;
    stats[STAT_PLANESWALKER_TYPES_KNOWN] = 1;
    for (int word = 0; word < PLANESWALKER_TYPE_ID_WORDS; ++word) {
        stats[STAT_PLANESWALKER_TYPES_0 + word] = definition[CARD_PLANESWALKER_TYPES_0 + word];
    }
    for (int word = 0; word < CREATURE_TYPE_ID_WORDS; ++word) {
        stats[STAT_CREATURE_TYPES_0 + word] = definition[CARD_CREATURE_TYPES_0 + word];
    }
    stats[STAT_MOUNTAIN] = definition[CARD_MOUNTAIN];
    stats[STAT_PLAINS] = definition[CARD_PLAINS];
    stats[STAT_ISLAND] = definition[CARD_ISLAND];
    stats[STAT_BASIC_LAND_TYPES] = definition[CARD_BASIC_LAND_TYPES];
    stats[STAT_MANA_VALUE] = definition[CARD_MANA_VALUE];
    stats[STAT_CURRENT_COLORS] = -2;
    stats[STAT_LEGENDARY] = definition[CARD_LEGENDARY];
}

__device__ void initialize_prepared_permanent(const ActionState &state, int slot,
    const int *definition, int entry_counter_amount, int copy_slot, const int *prepared_face,
    int chosen_color) {
    int *obj = state.objects + slot * OBJECT_WORDS;
    int *stats = state.stats + slot * STAT_WORDS;
    int *combat = state.combat + slot * COMBAT_WORDS;
    for (int word = 0; word < STAT_WORDS; ++word) {
        stats[word] = 0;
    }
    for (int word = 0; word < COMBAT_WORDS; ++word) {
        combat[word] = 0;
    }
    bool creature = (definition[CARD_TYPES] & TYPE_CREATURE) != 0;
    stats[STAT_KNOWN] = creature;
    initialize_printed_characteristics(state, slot, definition);
    // Control tenure belongs to every permanent, including a future creature.
    combat[CB_KNOWN] = 1;
    combat[CB_INCARNATION] = obj[F_INCARNATION];
    state.turn_objects[slot * TURN_OBJECT_WORDS + TO_OUTSIDE_ELIGIBILITY_LIFETIME] = 0;
    state.turn_objects[slot * TURN_OBJECT_WORDS + TO_CARD_PUBLIC_LIFETIME] = 0;
    state.turn_objects[slot * TURN_OBJECT_WORDS + TO_ATTACHMENT_TIMESTAMP] = 0;
    state.turn_objects[slot * TURN_OBJECT_WORDS + TO_UNTAP_ALLOWED] = 1;
    state.turn_objects[slot * TURN_OBJECT_WORDS + TO_LIBRARY_RANK] = -1;
    state.turn_objects[slot * TURN_OBJECT_WORDS + TO_LIBRARY_LOWER_PLUS_ONE] = 0;
    state.turn_objects[slot * TURN_OBJECT_WORDS + TO_LIBRARY_UPPER_PLUS_ONE] = 0;
    state.turn_objects[slot * TURN_OBJECT_WORDS + TO_EXHAUST_LIFETIME] = obj[F_INCARNATION];
    state.turn_objects[slot * TURN_OBJECT_WORDS + TO_EXHAUST_USED] = 0;
    state.turn_objects[slot * TURN_OBJECT_WORDS + TO_LOYALTY_USED_TURN] = -2;
    state.turn_objects[slot * TURN_OBJECT_WORDS + TO_LOYALTY_HISTORY_TURN] = -1;
    if (definition[CARD_KIND] == CARD_KIND_PLANESWALKER) {
        obj[F_LOYALTY] = definition[CARD_LOYALTY];
    }
    // Entry belongs to this actual battlefield lifetime, independently of control.
    state.turn_objects[slot * TURN_OBJECT_WORDS + TO_ENTRY_INCARNATION] = obj[F_INCARNATION];
    state.turn_objects[slot * TURN_OBJECT_WORDS + TO_ENTRY_TURN] = state.header[H_TURN];
    state.turn_objects[slot * TURN_OBJECT_WORDS + TO_ENTRY_HISTORY_TURN] = state.header[H_TURN];
    state.turn_objects[slot * TURN_OBJECT_WORDS + TO_ATTACK_INCARNATION] = obj[F_INCARNATION];
    state.turn_objects[slot * TURN_OBJECT_WORDS + TO_LAST_ATTACK_TURN] = 0;
    state.turn_objects[slot * TURN_OBJECT_WORDS + TO_ATTACK_HISTORY_TURN] = state.header[H_TURN];
    bind_source_abilities(state, slot);
    initialize_entry_counters(state, slot, definition, entry_counter_amount);
    int *designation = state.turn_objects + slot * TURN_OBJECT_WORDS;
    designation[TO_PREPARATION_LIFETIME] = 0;
    designation[TO_PREPARATION_PARTNER] = 0;
    designation[TO_PREPARATION_PARTNER_LIFETIME] = 0;
    if (copy_slot >= 0) {
        if (copy_slot) {
            commit_reserved_preparation(state, slot, copy_slot, prepared_face);
        }
    } else {
        initialize_preparation(state, slot, definition);
    }
    if (chosen_color >= -2) {
        designation[TO_CHOSEN_COLOR_LIFETIME] = obj[F_INCARNATION];
        designation[TO_CHOSEN_COLOR] = chosen_color;
        if (definition[CARD_ENTRY_COLOR_CHOICE]) {
            finish_resolution_choice(state.header);
            state.header[H_ENTRY_ANNOUNCEMENT] = 0;
        }
    } else {
        commit_entry_color(state, slot, definition);
    }
}

// Compatibility entry for token, land and suspended zone-duration callers.
// Ordinary spell/graveyard entry uses the prepared service above.
__device__ void initialize_permanent(
    const ActionState &state, int slot, const int *definition, int entry_counter_amount) {
    initialize_prepared_permanent(state, slot, definition, entry_counter_amount, -1, nullptr, -3);
}

// Preflight the whole payment before any tap, disclosure or stack mutation.
__device__ bool validate_payment(const ActionState &state, const int *request, int player,
    const int *payments, int capacity, const ManaCostView &cost, int &events,
    int *planned_departures, ManaUseView use) {
    int start = request[ANN_PLAN_START], count = request[ANN_PLAN_COUNT];
    if (start < 0 || start > capacity || count < 0 || count > capacity - start) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    int available[MANA_TYPE_COUNT];
    int restricted[RESTRICTED_MANA_WORDS];
    copy_restricted_mana(state.restricted_mana, restricted);
    for (int color = 0; color < MANA_TYPE_COUNT; ++color) {
        available[color] = state.mana[player * MANA_TYPE_COUNT + color];
        if (available[color] < 0) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
    }
    int source_events = 0, departure_facts = 0;
    for (int index = 0; index < count; ++index) {
        const int *payment = payments + (start + index) * PAYMENT_SOURCE_WORDS;
        ManaSourceActivation output;
        if (!prepare_mana_source(state, payment[PAY_SLOT], payment[PAY_INCARNATION],
                payment[PAY_ABILITY], player, payment[PAY_MANA_CHOICE], output)) {
            return false;
        }
        for (int previous = 0; previous < index; ++previous) {
            if (payments[(start + previous) * PAYMENT_SOURCE_WORDS + PAY_SLOT] ==
                payment[PAY_SLOT]) {
                fail(state.header, ERR_COMMAND);
                return false;
            }
        }
        if (available[output.color] > 2147483647 - output.amount ||
            source_events > EVENTS - output.events) {
            fail(state.header, ERR_CAPACITY);
            return false;
        }
        if (output.amount && !add_restricted_mana(state.header, restricted, player, output.color,
                                 output.restriction, output.amount)) {
            return false;
        }
        available[output.color] += output.amount;
        if (available[3] > 2147483647 - output.red_bonus) {
            fail(state.header, ERR_CAPACITY);
            return false;
        }
        available[3] += output.red_bonus;
        source_events += output.events;
        departure_facts += output.departure_facts;
    }
    int spent_colors;
    if (!validate_mana_spending(state.header, request, available, cost, spent_colors) ||
        !validate_restricted_spending(state.header, request, player, available, restricted,
            state.restricted_spends, state.restricted_spend_capacity, use)) {
        return false;
    }
    if (source_events > EVENTS - spent_colors) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    events = source_events + spent_colors;
    if (planned_departures) {
        *planned_departures = departure_facts;
    }
    return preflight_source_fact_space(*state.source_info, departure_facts);
}

__device__ void commit_payment(const ActionState &state, const int *request, int player,
    const int *payments, int slot, int incarnation, int instance) {
    int start = request[ANN_PLAN_START], count = request[ANN_PLAN_COUNT];
    // Preflight already bounded count by source event capacity. Retain amounts
    // before costs mutate any producing source, using the same current world.
    int amounts[EVENTS], bonuses[EVENTS];
    for (int index = 0; index < count; ++index) {
        const int *payment = payments + (start + index) * PAYMENT_SOURCE_WORDS;
        ManaSourceActivation output;
        if (!prepare_mana_source(state, payment[PAY_SLOT], payment[PAY_INCARNATION],
                payment[PAY_ABILITY], player, payment[PAY_MANA_CHOICE], output)) {
            return;
        }
        amounts[index] = output.amount;
        bonuses[index] = output.red_bonus;
    }
    for (int index = 0; index < count; ++index) {
        const int *payment = payments + (start + index) * PAYMENT_SOURCE_WORDS;
        const int *ability =
            resolve_activated_ability(state, payment[PAY_SLOT], payment[PAY_ABILITY], player);
        int color;
        if (!mana_source_color(
                state, payment[PAY_SLOT], ability, payment[PAY_MANA_CHOICE], color)) {
            return;
        }
        commit_mana_source(
            state, payment[PAY_SLOT], ability, color, player, amounts[index], bonuses[index]);
    }
    commit_restricted_spending(state.restricted_mana, request, player, state.restricted_spends);
    const int *obj = state.objects + slot * OBJECT_WORDS;
    if (incarnation < 0) {
        incarnation = obj[F_INCARNATION];
    }
    for (int color = 0; color < MANA_TYPE_COUNT; ++color) {
        int amount = request[ANN_WHITE + color];
        if (!amount) {
            continue;
        }
        state.mana[player * MANA_TYPE_COUNT + color] -= amount;
        if (state.mana_observer.arena) {
            int ordinary = amount;
            for (int index = 0; index < request[ANN_RESTRICTED_COUNT]; ++index) {
                const int *allocation =
                    state.restricted_spends +
                    (request[ANN_RESTRICTED_START] + index) * RESTRICTED_SPEND_WORDS;
                if (allocation[RMS_COLOR] != color) {
                    continue;
                }
                ordinary -= allocation[RMS_AMOUNT];
                observe_mana(state.mana_observer, state.header, MO_KIND_SPEND, player, slot,
                    incarnation, obj[F_DEFINITION], request[ANN_ABILITY], color,
                    allocation[RMS_RESTRICTION], allocation[RMS_AMOUNT], MO_REASON_PAYMENT,
                    instance);
            }
            if (ordinary) {
                observe_mana(state.mana_observer, state.header, MO_KIND_SPEND, player, slot,
                    incarnation, obj[F_DEFINITION], request[ANN_ABILITY], color, MR_NONE, ordinary,
                    MO_REASON_PAYMENT, instance);
            }
        }
        turn_event(
            state.header, state.events, EV_MANA_SPENT, slot, incarnation, player, obj[F_CREATURE]);
        int *event = state.events + (state.header[H_EVENT_COUNT] - 1) * EVENT_WORDS;
        event[E_COLOR] = color;
        event[E_AMOUNT] = amount;
        trace(state.header, state.logs, T_PAYMENT, slot, incarnation, instance, color, amount,
            state.header[H_BOUNDARY_GROUP], state.tracing);
    }
}

__device__ bool validate_action_target(
    const ActionState &state, const int *request, int player, int filter, int &related_instance) {
    if (!filter) {
        if (request[ANN_TARGET] || request[ANN_TARGET_INCARNATION]) {
            fail(state.header, ERR_COMMAND);
            return false;
        }
        return true;
    }
    int frame[FRAME_WORDS] = {};
    frame[FR_TARGET_FILTER] = filter;
    frame[FR_CONTROLLER] = player;
    frame[FR_SOURCE] = request[ANN_SLOT];
    frame[FR_INCARNATION] = request[ANN_INCARNATION];
    int target = request[ANN_TARGET];
    if (!target && optional_target(filter)) {
        if (request[ANN_TARGET_INCARNATION]) {
            fail(state.header, ERR_COMMAND);
            return false;
        }
        return true;
    }
    frame[FR_TARGET] = target;
    frame[FR_TARGET_INCARNATION] = request[ANN_TARGET_INCARNATION];
    int result = legal_target(frame, state.objects, target, state.slots, state.stats,
        {state.definitions, state.definition_count, state.colors},
        {state.header, state.stack, state.combat, state.turn_objects});
    if (result != 1) {
        fail(state.header, result < 0 ? ERR_UNKNOWN : ERR_COMMAND);
        return false;
    }
    if (!target_lifetime_matches(
            state.objects, target, request[ANN_TARGET_INCARNATION], state.slots)) {
        fail(state.header, ERR_STALE);
        return false;
    }
    if (stack_spell_profile(filter)) {
        int selected = target_spell_index(
            state.header, state.stack, frame, target, request[ANN_TARGET_INCARNATION]);
        if (selected >= 0) {
            related_instance = state.stack[selected * FRAME_WORDS + FR_INSTANCE];
        }
    }
    return true;
}

__device__ int *push_action_frame(const ActionState &state, const int *request, int player,
    int slot, int program, int target_filter, bool spell, int related_instance) {
    int *header = state.header;
    const int *obj = state.objects + slot * OBJECT_WORDS;
    int *frame = state.stack + header[H_STACK_COUNT]++ * FRAME_WORDS;
    for (int word = 0; word < FRAME_WORDS; ++word) {
        frame[word] = 0;
    }
    frame[FR_SPELL] = spell;
    frame[FR_ABILITY_KIND] = spell ? STACK_ABILITY_KIND_UNKNOWN : STACK_ABILITY_KIND_ACTIVATED;
    frame[FR_REPLICATE_COUNT] = spell ? request[ANN_REPLICATE_COUNT] : 0;
    frame[FR_CHOSEN_X] = request[ANN_CHOSEN_X];
    frame[FR_ABILITY] = request[ANN_ABILITY];
    frame[FR_TARGET_FILTER] = target_filter;
    frame[FR_TARGET] = !request[ANN_TARGET] && optional_target(target_filter)
                           ? TARGET_SELECTION_NONE
                           : request[ANN_TARGET];
    frame[FR_TARGET_INCARNATION] = request[ANN_TARGET_INCARNATION];
    frame[FR_VALID] = 1;
    frame[FR_INSTANCE] = header[H_NEXT_INSTANCE]++;
    frame[FR_SOURCE] = slot;
    frame[FR_INCARNATION] = obj[F_INCARNATION];
    frame[FR_CONTROLLER] = player;
    frame[FR_PROGRAM] = program;
    frame[FR_EVENT_SUBJECT] = slot;
    frame[FR_EVENT_SUBJECT_INCARNATION] = obj[F_INCARNATION];
    frame[FR_EVENT_GROUP] = header[H_BOUNDARY_GROUP];
    frame[FR_RELATED_STACK_INSTANCE] = related_instance;
    return frame;
}

// A target is committed successfully before this occurrence is published.
// Controller means the targeting spell/ability's controller for this event.
__device__ void publish_targeting(const ActionState &state, const int *frame) {
    if (frame[FR_TARGET_SET_TYPES]) {
        for (int group = 0; group < 8; ++group) {
            int slot = frame[FR_TARGET_SET_0_SLOT + group * 2];
            if (slot > 0) {
                turn_event(state.header, state.events, EV_BECOMES_TARGET, slot,
                    frame[FR_TARGET_SET_0_INCARNATION + group * 2], frame[FR_CONTROLLER],
                    state.objects[slot * OBJECT_WORDS + F_CREATURE]);
                state.events[(state.header[H_EVENT_COUNT] - 1) * EVENT_WORDS + E_STACK_INSTANCE] =
                    frame[FR_INSTANCE];
            }
        }
    }
    for (int role = 0; role < TARGET_ROLES; ++role) {
        int view[FRAME_WORDS];
        target_role_frame(frame, role, view);
        if (!view[FR_TARGET_FILTER] || view[FR_TARGET] <= 0) {
            continue;
        }
        int slot = view[FR_TARGET];
        // One occurrence per targeted object, even if future roles overlap.
        bool duplicate = false;
        for (int prior = 0; prior < role; ++prior) {
            duplicate |= slot == frame[target_role_word(frame, prior, FR_TARGET)];
        }
        if (duplicate) {
            continue;
        }
        turn_event(state.header, state.events, EV_BECOMES_TARGET, slot, view[FR_TARGET_INCARNATION],
            frame[FR_CONTROLLER], state.objects[slot * OBJECT_WORDS + F_CREATURE]);
        int *event = state.events + (state.header[H_EVENT_COUNT] - 1) * EVENT_WORDS;
        event[E_STACK_INSTANCE] = frame[FR_INSTANCE];
    }
}
