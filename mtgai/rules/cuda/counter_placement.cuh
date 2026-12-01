// Private consumer declaration avoids unrelated shared-header invalidation.
__device__ int current_subtype_matches(const int *object, const int *stat, int subtype);

// Counter placement implementation shared by split and combined builds.
// CR 614.5: each live additive rule modifies this placement exactly once.
// The admitted additive family commutes; no replacement ordering choice is lost.
__device__ bool replaced_counter_amount(int *header, const ContinuousRulesView &rules, int creature,
    int controller, int field, int requested, int &amount) {
    if (requested < 0) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    amount = requested;
    if (!requested || field != F_COUNTERS || creature == 0) {
        return true;
    }
    long long total = requested;
    for (int index = 0; index < rules.count; ++index) {
        const int *rule = rules.subscriptions + index * SUB_WORDS;
        if (rule[SUB_STATIC_RULE] != STATIC_CONTROLLER_CREATURE_EXTRA_PLUS_COUNTER ||
            !rule[SUB_ENABLED] || !rule[SUB_ACTIVE] ||
            !live_source(rules.objects, rule[SUB_SOURCE], rule[SUB_INCARNATION], rules.slots)) {
            continue;
        }
        const int *source = rules.objects + rule[SUB_SOURCE] * OBJECT_WORDS;
        if (source[F_DEFINITION] != rule[SUB_DEFINITION] ||
            ability_loss_timestamp(rules.effects, rules.objects, rules.subscriptions, rules.count,
                rule[SUB_SOURCE], rules.slots)) {
            continue;
        }
        if (controller < 0 || controller >= PLAYER_COUNT || source[F_CONTROLLER] < 0 ||
            source[F_CONTROLLER] >= PLAYER_COUNT) {
            fail(header, ERR_UNKNOWN);
            return false;
        }
        if (source[F_CONTROLLER] != controller) {
            continue;
        }
        if (creature < 0) {
            fail(header, ERR_UNKNOWN);
            return false;
        }
        if (rule[SUB_STATIC_VALUE] <= 0) {
            fail(header, ERR_PROGRAM);
            return false;
        }
        total += rule[SUB_STATIC_VALUE];
        if (total > 2147483647LL) {
            fail(header, ERR_CAPACITY);
            return false;
        }
    }
    amount = int(total);
    return true;
}

__device__ bool place_effect_counter(const CounterPlacementState &state, int slot, int incarnation,
    int field, int amount, int instance, int group, bool commit) {
    if ((field != F_CHARGE_COUNTERS && field != F_COUNTERS && field != F_LOYALTY &&
            field != F_STUN_COUNTERS && field != F_MINUS_COUNTERS && field != F_TIME_COUNTERS &&
            field != F_FINALITY_COUNTERS) ||
        amount < 0) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    if (!live_source(state.objects, slot, incarnation, state.rules.slots)) {
        return true; // A nontargeted write cannot mutate a departed lifetime.
    }
    if (!amount) {
        return true;
    }
    const int *obj = state.objects + slot * OBJECT_WORDS;
    if (!replaced_counter_amount(
            state.header, state.rules, obj[F_CREATURE], obj[F_CONTROLLER], field, amount, amount)) {
        return false;
    }
    const int *stats = state.stats + slot * STAT_WORDS;
    if ((field == F_COUNTERS || field == F_MINUS_COUNTERS) && obj[F_CREATURE] != 0 &&
        (!current_pt_known(stats) || stats[STAT_INCARNATION] != incarnation)) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    int *counter = state.objects + slot * OBJECT_WORDS + field;
    if (*counter < 0) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    if (*counter > 2147483647 - amount) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    if ((field == F_COUNTERS || field == F_MINUS_COUNTERS) && obj[F_CREATURE] != 0) {
        long long power = 0, toughness = 0;
        if (!current_power_toughness(state.header, state.objects, stats, state.effects, slot,
                state.rules, power, toughness)) {
            return false;
        }
        long long delta = field == F_COUNTERS ? amount : -(long long)amount;
        if (power + delta > 2147483647LL || toughness + delta > 2147483647LL ||
            power + delta < -2147483647LL || toughness + delta < -2147483647LL) {
            fail(state.header, ERR_CAPACITY);
            return false;
        }
    }
    if (!commit) {
        return true;
    }
    *counter += amount;
    trace(state.header, state.logs, T_COUNTER, slot, incarnation, instance, amount, *counter, group,
        state.tracing);
    return (field != F_COUNTERS && field != F_MINUS_COUNTERS) ||
           recalculate_stats(state.header, state.objects, state.stats, state.effects,
               state.rules.slots, state.rules.subscriptions, false, state.rules.definitions);
}

__device__ bool add_counter_to(
    const EffectState &state, int slot, int incarnation, int field, int amount) {
    CounterPlacementState placement = {state.header, state.objects, state.stats, state.effects,
        {state.effects, state.objects, state.actions->subscriptions,
            state.header[H_SUBSCRIPTION_COUNT], state.slots, state.stats, state.header[H_ACTIVE],
            {state.actions->definitions, state.actions->definition_count, state.actions->colors,
                state.actions->search_definitions, state.actions->search_definition_count}},
        state.logs, state.tracing};
    const int *frame = effect_frame(state);
    return place_effect_counter(
        placement, slot, incarnation, field, amount, frame[FR_INSTANCE], frame[FR_EVENT_GROUP]);
}

__device__ bool effect_counter_and_loyalty_event(
    const EffectState &state, int slot, int incarnation, int field, int amount) {
    const int *frame = effect_frame(state);
    if (!live_source(state.objects, slot, incarnation, state.slots)) {
        return true;
    }
    if (field == F_LOYALTY && amount > 0) {
        const int *object = state.objects + slot * OBJECT_WORDS;
        if (object[F_CREATURE] < 0 || object[F_CONTROLLER] < 0 ||
            object[F_CONTROLLER] >= PLAYER_COUNT) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
        if (state.header[H_BOUNDARY_GROUP] == 2147483647) {
            fail(state.header, ERR_CAPACITY);
            return false;
        }
    }
    if (!add_counter_to(state, slot, incarnation, field, amount)) {
        return false;
    }
    if (field == F_LOYALTY && amount > 0) {
        begin_turn_events(state.header, CONT_RESOLVE_EFFECT);
        ++state.header[H_BOUNDARY_GROUP];
        publish_loyalty_change(*state.actions, slot, amount, frame[FR_CONTROLLER]);
        state.header[H_MODE] = M_MATCH;
    }
    return true;
}

__device__ bool effect_target_counter(const EffectState &state, int field, int amount) {
    if (no_target_selected(effect_frame(state))) {
        return true;
    }
    if (field != F_COUNTERS && field != F_LOYALTY && field != F_STUN_COUNTERS &&
        field != F_MINUS_COUNTERS) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    const int *frame = effect_frame(state);
    return effect_counter_and_loyalty_event(
        state, frame[FR_TARGET], frame[FR_TARGET_INCARNATION], field, amount);
}

// A selected role is borrowed from the already legality-filtered resolving frame.
// This instruction places +1/+1 counters without changing another target role.
__device__ bool effect_target_role_plus_counter(const EffectState &state, int role, int amount) {
    if (role < 0 || role >= 2 || amount < 0) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    int view[FRAME_WORDS];
    target_role_frame(effect_frame(state), role, view);
    if (!view[FR_TARGET_FILTER] || no_target_selected(view)) {
        return true;
    }
    return add_counter_to(state, view[FR_TARGET], view[FR_TARGET_INCARNATION], F_COUNTERS, amount);
}

// One target group is a single counter instruction. Preflight every live recipient
// before the shared placement service commits any counter or replacement amount.
__device__ bool effect_target_group_counter(const EffectState &state, int field, int amount) {
    if ((field != F_COUNTERS && field != F_STUN_COUNTERS && field != F_MINUS_COUNTERS) ||
        amount < 0) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    const int *frame = effect_frame(state);
    if (frame[FR_TARGET] > 0 && frame[FR_TARGET] == frame[FR_SECONDARY_TARGET]) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    CounterPlacementState placement = {state.header, state.objects, state.stats, state.effects,
        {state.effects, state.objects, state.actions->subscriptions,
            state.header[H_SUBSCRIPTION_COUNT], state.slots, state.stats, state.header[H_ACTIVE],
            {state.actions->definitions, state.actions->definition_count, state.actions->colors,
                state.actions->search_definitions, state.actions->search_definition_count}},
        state.logs, state.tracing};
    int trace_rows = 0;
    for (int commit = 0; commit < 2; ++commit) {
        for (int role = 0; role < 2; ++role) {
            int view[FRAME_WORDS];
            target_role_frame(frame, role, view);
            if (!view[FR_TARGET_FILTER] || no_target_selected(view)) {
                continue;
            }
            if (!commit && amount > 0 &&
                live_source(
                    state.objects, view[FR_TARGET], view[FR_TARGET_INCARNATION], state.slots)) {
                ++trace_rows;
            }
            if (!place_effect_counter(placement, view[FR_TARGET], view[FR_TARGET_INCARNATION],
                    field, amount, frame[FR_INSTANCE], frame[FR_EVENT_GROUP], commit != 0)) {
                return false;
            }
        }
        if (!commit && state.tracing &&
            (state.header[H_TRACE_COUNT] < 0 ||
                state.header[H_TRACE_COUNT] > TRACES - trace_rows)) {
            fail(state.header, ERR_CAPACITY);
            return false;
        }
    }
    return true;
}

// CR 603.3a/608.2h: the placed ability retains its controller, and this
// nontargeted instruction uses the current creature set at resolution.
// Membership and every replacement placement are preflighted before writes.
__device__ bool effect_controller_counters(const EffectState &state, int field, int amount,
    int minimum, int subtype, int token_type = 0, int excluded_slot = 0,
    int excluded_incarnation = 0, bool commit_placements = true, int reserved_traces = 0,
    int recipient_controller = -1) {
    const int *frame = effect_frame(state);
    const int controller = recipient_controller < 0 ? frame[FR_CONTROLLER] : recipient_controller;
    if (field != F_COUNTERS || amount < 0 || minimum < 0 || controller < 0 ||
        controller >= PLAYER_COUNT) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    CounterPlacementState placement = {state.header, state.objects, state.stats, state.effects,
        {state.effects, state.objects, state.actions->subscriptions,
            state.header[H_SUBSCRIPTION_COUNT], state.slots, state.stats, state.header[H_ACTIVE],
            {state.actions->definitions, state.actions->definition_count, state.actions->colors,
                state.actions->search_definitions, state.actions->search_definition_count}},
        state.logs, state.tracing};
    int trace_rows = reserved_traces;
    for (int commit = 0; commit < (commit_placements ? 2 : 1); ++commit) {
        for (int slot = 1; slot < state.slots; ++slot) {
            const int *object = state.objects + slot * OBJECT_WORDS;
            int member = controller_creature_membership(object, controller);
            if (subtype) {
                // CR 109.2: a subtype-only description means permanents, including
                // Kindred; source departure does not affect the saved controller.
                member = 0;
                if ((object[F_ZONE] < 0 || object[F_ZONE] == Z_BATTLEFIELD) &&
                    (object[F_CONTROLLER] < 0 || object[F_CONTROLLER] >= PLAYER_COUNT ||
                        object[F_CONTROLLER] == controller)) {
                    const int *stat = state.stats + slot * STAT_WORDS;
                    int match = current_subtype_matches(object, stat, subtype);
                    member = !match ? 0
                             : object[F_ZONE] < 0 || object[F_CONTROLLER] < 0 ||
                                     object[F_CONTROLLER] >= PLAYER_COUNT
                                 ? -1
                                 : match;
                }
            }
            if (token_type) {
                const int *stat = state.stats + slot * STAT_WORDS;
                const int index = token_type - CREATURE_TYPE_ID_FIRST;
                int match = stat[STAT_INCARNATION] != object[F_INCARNATION] ? -1
                            : (stat[STAT_CREATURE_TYPES_0 + index / CREATURE_TYPE_ID_BITS] &
                                  (1 << (index % CREATURE_TYPE_ID_BITS)))
                                ? 1
                            : stat[STAT_CREATURE_TYPES_KNOWN] == 1 ? 0
                                                                   : -1;
                member = object[F_ZONE] != Z_BATTLEFIELD && object[F_ZONE] >= 0            ? 0
                         : object[F_CONTROLLER] >= 0 && object[F_CONTROLLER] != controller ? 0
                         : object[F_TOKEN] == 0 || match == 0                              ? 0
                         : slot == excluded_slot && object[F_INCARNATION] == excluded_incarnation
                             ? 0
                         : object[F_ZONE] < 0 || object[F_CONTROLLER] < 0 || object[F_TOKEN] < 0 ||
                                 match < 0
                             ? -1
                             : 1;
            }
            if (slot == excluded_slot && object[F_INCARNATION] == excluded_incarnation) {
                member = 0;
            }
            if (member && minimum) {
                const int counter_match =
                    recipient_counter_matches(object, F_COUNTERS + 1, minimum);
                // A known negative counter criterion excludes even an otherwise
                // unknown possible member. Unknown qualification never means zero.
                member = counter_match == 0 ? 0 : member < 0 ? -1 : counter_match;
            }
            if (member < 0) {
                fail(state.header, ERR_UNKNOWN);
                return false;
            }
            if (!commit && member && amount) {
                ++trace_rows;
            }
            if (member && !place_effect_counter(placement, slot, object[F_INCARNATION], field,
                              amount, frame[FR_INSTANCE], frame[FR_EVENT_GROUP], commit != 0)) {
                return false;
            }
        }
        if (!commit && state.tracing &&
            (state.header[H_TRACE_COUNT] < 0 ||
                state.header[H_TRACE_COUNT] > TRACES - trace_rows)) {
            fail(state.header, ERR_CAPACITY);
            return false;
        }
    }
    return true;
}

// CR 608.2b/c: the independently legal player role selects the current cohort
// only when this instruction executes, after any earlier destruction instruction.
__device__ bool effect_target_player_creature_counters(
    const EffectState &state, int role, int amount) {
    if (role < 0 || role >= 2 || amount < 0) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    int view[FRAME_WORDS];
    target_role_frame(effect_frame(state), role, view);
    if (!view[FR_TARGET_FILTER] || no_target_selected(view)) {
        return true;
    }
    const int controller = target_player(view[FR_TARGET]);
    if (controller < 0 || target_profile(view[FR_TARGET_FILTER]) != TARGET_FILTER_PLAYER) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    return effect_controller_counters(
        state, F_COUNTERS, amount, 0, 0, 0, 0, 0, true, 0, controller);
}

// Nontargeted event-subject placement retains the attacker's exact lifetime.
__device__ bool effect_event_subject_counter_value(const EffectState &state, int field) {
    if (field != F_COUNTERS || state.header[H_VALUE] < 0) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    const int *frame = effect_frame(state);
    int slot = frame[FR_EVENT_SUBJECT], incarnation = frame[FR_EVENT_SUBJECT_INCARNATION];
    if (!live_source(state.objects, slot, incarnation, state.slots)) {
        return true;
    }
    return add_counter_to(state, slot, incarnation, field, state.header[H_VALUE]);
}

__device__ bool effect_controller_creature_counters(
    const EffectState &state, int field, int amount, int minimum) {
    return effect_controller_counters(state, field, amount, minimum, 0);
}

__device__ bool effect_controller_subtype_counters(
    const EffectState &state, int subtype, int amount) {
    return effect_controller_counters(state, F_COUNTERS, amount, 0, subtype);
}

// Current token/type/controller membership excludes only the saved created lifetime.
__device__ bool effect_other_controlled_token_type_counters(
    const EffectState &state, int type, int amount) {
    if (type < CREATURE_TYPE_ID_FIRST || type >= CREATURE_TYPE_ID_FIRST + CREATURE_TYPE_ID_COUNT ||
        state.header[H_CREATED_TOKEN_FRAME] != effect_frame(state)[FR_INSTANCE] ||
        state.header[H_CREATED_TOKEN_SLOT] <= 0) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    return effect_controller_counters(state, F_COUNTERS, amount, 0, 0, type,
        state.header[H_CREATED_TOKEN_SLOT], state.header[H_CREATED_TOKEN_INCARNATION]);
}

// CR 118.3/118.12/608.2d: an impossible optional counter cost is not a legal choice.
// Reuse this current-lifetime predicate before the question and before payment.
__device__ bool prepare_source_counter_cost(
    const EffectState &state, int field, int cost, bool &available) {
    available = false;
    if (field != F_COUNTERS || cost != 1) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    const int *frame = effect_frame(state);
    int slot = frame[FR_SOURCE], incarnation = frame[FR_INCARNATION];
    if (slot <= 0 || slot >= state.slots) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    const int *object = state.objects + slot * OBJECT_WORDS;
    if (object[F_INCARNATION] < 0 || object[F_ZONE] < 0) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    if (object[F_INCARNATION] != incarnation || object[F_ZONE] != Z_BATTLEFIELD) {
        return true;
    }
    if (object[field] < 0) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    if (!object[field]) {
        return true; // An impossible optional cost is not a partial payment.
    }
    const int *stats = state.stats + slot * STAT_WORDS;
    if (object[F_CREATURE] < 0 ||
        (object[F_CREATURE] &&
            (!current_pt_known(stats) || stats[STAT_INCARNATION] != incarnation))) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    if (object[F_CREATURE]) {
        long long power = 0, toughness = 0;
        const ContinuousRulesView rules = {state.effects, state.objects,
            state.actions->subscriptions, state.header[H_SUBSCRIPTION_COUNT], state.slots,
            state.stats, state.header[H_ACTIVE],
            {state.actions->definitions, state.actions->definition_count, state.actions->colors,
                state.actions->search_definitions, state.actions->search_definition_count}};
        if (!current_power_toughness(
                state.header, state.objects, stats, state.effects, slot, rules, power, toughness)) {
            return false;
        }
        if (power - 1 < -2147483647LL || toughness - 1 < -2147483647LL) {
            fail(state.header, ERR_CAPACITY);
            return false;
        }
    }
    available = true;
    return true;
}

__device__ bool effect_may_pay_source_counter(const EffectState &state, int field, int cost) {
    bool available = false;
    if (!prepare_source_counter_cost(state, field, cost, available)) {
        return false;
    }
    if (!available) {
        state.header[H_VALUE] = 0;
        finish_resolution_choice(state.header);
        return true;
    }
    return effect_may(state);
}

// Cost is exactly one counter; amount is the per-recipient placement.
// Preflight all current recipients before payment, and finish before any SBA.
__device__ bool effect_pay_source_counter_other_creatures(
    const EffectState &state, int field, int amount) {
    if (amount <= 0) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    bool available = false;
    if (!prepare_source_counter_cost(state, field, 1, available)) {
        return false;
    }
    if (!available) {
        return true;
    }
    const int *frame = effect_frame(state);
    int slot = frame[FR_SOURCE], incarnation = frame[FR_INCARNATION];
    int *object = state.objects + slot * OBJECT_WORDS;
    if (!effect_controller_counters(state, field, amount, 0, 0, 0, slot, incarnation, false, 1)) {
        return false;
    }
    --object[field];
    trace(state.header, state.logs, T_COUNTER, slot, incarnation, frame[FR_INSTANCE], -1,
        object[field], frame[FR_EVENT_GROUP], state.tracing);
    return effect_controller_counters(state, field, amount, 0, 0, 0, slot, incarnation) &&
           recalculate_stats(state.header, state.objects, state.stats, state.effects, state.slots,
               state.actions->subscriptions, false,
               {state.actions->definitions, state.actions->definition_count, state.actions->colors,
                   state.actions->search_definitions, state.actions->search_definition_count});
}

// CR205.3j/608.2h: evaluate the current controlled subtype union once when
// this resolving instruction starts. Duplicate objects and nonwalkers add none.
__device__ bool controlled_planeswalker_type_count(const EffectState &state, int &count) {
    int words[PLANESWALKER_TYPE_ID_WORDS] = {0};
    int player = effect_frame(state)[FR_CONTROLLER];
    if (player < 0 || player >= PLAYER_COUNT) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    for (int slot = 1; slot < state.slots; ++slot) {
        const int *object = state.objects + slot * OBJECT_WORDS;
        if ((object[F_ZONE] >= 0 && object[F_ZONE] != Z_BATTLEFIELD) ||
            (object[F_CONTROLLER] >= 0 && object[F_CONTROLLER] != player)) {
            continue;
        }
        const int *stat = state.stats + slot * STAT_WORDS;
        bool current = stat[STAT_INCARNATION] == object[F_INCARNATION];
        if (current && stat[STAT_TYPES] >= 0 && !(stat[STAT_TYPES] & TYPE_PLANESWALKER)) {
            continue;
        }
        if (object[F_ZONE] != Z_BATTLEFIELD || object[F_CONTROLLER] != player || !current ||
            stat[STAT_TYPES] < 0 || stat[STAT_PLANESWALKER_TYPES_KNOWN] != 1) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
        for (int word = 0; word < PLANESWALKER_TYPE_ID_WORDS; ++word) {
            words[word] |= stat[STAT_PLANESWALKER_TYPES_0 + word];
        }
    }
    count = 0;
    for (int word = 0; word < PLANESWALKER_TYPE_ID_WORDS; ++word) {
        count += __popc((unsigned int)words[word]);
    }
    return true;
}

// All currently represented permanent/player counter kinds participate. Unknown
// kinds/totals never become zero through candidate construction.
__device__ int proliferate_permanent_member(const ActionState &state, int slot) {
    const int *object = state.objects + slot * OBJECT_WORDS;
    if (object[F_ZONE] >= 0 && object[F_ZONE] != Z_BATTLEFIELD) {
        return 0;
    }
    bool positive = false, unknown = object[F_ZONE] < 0;
    for (int field = F_COUNTERS; field <= F_FINALITY_COUNTERS; ++field) {
        positive |= object[field] > 0;
        unknown |= object[field] < 0;
    }
    return object[F_ZONE] == Z_BATTLEFIELD && positive ? 1 : unknown ? -1 : 0;
}

__device__ int proliferate_player_member(const int *header, int player) {
    bool positive = false, unknown = false;
    for (int kind = 0; kind < 5; ++kind) {
        int count = header[H_PLAYER_COUNTER0_POISON + player * 5 + kind];
        positive |= count > 0;
        unknown |= count < 0;
    }
    return positive ? 1 : unknown ? -1 : 0;
}

// Selection is untargeted. Providers select one eligible member or finish the
// subset; the existing request identity rejects duplicates, stale and wrong-seat
// answers before selection state or gameplay changes.
__device__ int preflight_proliferate_answer(const ActionState &state, const int *command) {
    const int *header = state.header;
    int value = command[RESOLUTION_CHOICE_CMD_VALUE];
    if (command[C_KIND] != CMD_CHOOSE_RESOLUTION ||
        header[H_CHOICE_KIND] != CHOICE_KIND_PROLIFERATE ||
        !resolution_choice_identity(
            state, command[RESOLUTION_CHOICE_CMD_PLAYER], command[RESOLUTION_CHOICE_CMD_REQUEST]) ||
        command[4] || header[H_CHOICE_ANSWER] != -1) {
        return ERR_COMMAND;
    }
    const int *frame = state.stack + (header[H_STACK_COUNT] - 1) * FRAME_WORDS;
    if (value > 0) {
        if (value >= state.slots || state.choice_options[value] <= 0 ||
            state.choice_options[value] != state.objects[value * OBJECT_WORDS + F_INCARNATION] ||
            proliferate_permanent_member(state, value) != 1) {
            return ERR_COMMAND;
        }
    } else if (value < 0) {
        if (value < -PLAYER_COUNT) {
            return ERR_COMMAND;
        }
        int player = -value - 1;
        if (player < 0 || player >= PLAYER_COUNT ||
            (frame[GROUP_CHOICE_FIRST_INCARNATION] & (1 << player)) ||
            proliferate_player_member(header, player) != 1) {
            return ERR_COMMAND;
        }
    }
    return 0;
}

__device__ void apply_proliferate_choice(const ActionState &state, const int *command) {
    int *header = state.header;
    int value = command[RESOLUTION_CHOICE_CMD_VALUE];
    int error = preflight_proliferate_answer(state, command);
    if (error) {
        fail(header, error);
        return;
    }
    // -1 is a valid selected player; use a separate ready marker in choice_slot.
    header[H_CHOICE_ANSWER] = value;
    header[H_CHOICE_SLOT] = 1;
    ++header[H_COMMAND];
    header[H_MODE] = M_RESOLVE;
}

__device__ bool effect_proliferate_controlled_planeswalker_types(const EffectState &state) {
    int *header = state.header;
    int *frame = effect_frame(state);
    int &remaining = frame[GROUP_CHOICE_FIRST_SLOT];
    int &players = frame[GROUP_CHOICE_FIRST_INCARNATION];
    if (!remaining) {
        int count = 0;
        if (!controlled_planeswalker_type_count(state, count)) {
            return false;
        }
        if (!count) {
            return true;
        }
        remaining = count;
        players = 0;
    }
    if (!header[H_CHOICE_KIND]) {
        // Preflight candidate knowledge before writing an envelope/options.
        for (int slot = 1; slot < state.slots; ++slot) {
            if (proliferate_permanent_member(*state.actions, slot) < 0) {
                fail(header, ERR_UNKNOWN);
                return false;
            }
        }
        for (int player = 0; player < PLAYER_COUNT; ++player) {
            if (proliferate_player_member(header, player) < 0) {
                fail(header, ERR_UNKNOWN);
                return false;
            }
        }
        if (!begin_resolution_choice(*state.actions, CHOICE_KIND_PROLIFERATE, frame[FR_CONTROLLER],
                frame[FR_INSTANCE], 0, 0)) {
            return false;
        }
        for (int slot = 1; slot < state.slots; ++slot) {
            state.actions->choice_options[slot] =
                proliferate_permanent_member(*state.actions, slot) == 1
                    ? state.objects[slot * OBJECT_WORDS + F_INCARNATION]
                    : 0;
        }
        header[H_CHOICE_SLOT] = 0;
        return false;
    }
    if (header[H_CHOICE_KIND] != CHOICE_KIND_PROLIFERATE ||
        header[H_CHOICE_FRAME] != frame[FR_INSTANCE] ||
        header[H_CHOICE_PLAYER] != frame[FR_CONTROLLER]) {
        fail(header, ERR_STALE);
        return false;
    }
    if (!header[H_CHOICE_SLOT]) {
        header[H_MODE] = M_OBJECT_CHOICE;
        return false;
    }
    int answer = header[H_CHOICE_ANSWER];
    if (answer) {
        if (header[H_CHOICE_REQUEST] == 2147483647) {
            fail(header, ERR_CAPACITY);
            return false;
        }
        if (answer > 0) {
            state.actions->choice_options[answer] *= -1;
        } else {
            players |= 1 << (-answer - 1);
        }
        ++header[H_CHOICE_REQUEST];
        header[H_CHOICE_ANSWER] = -1;
        header[H_CHOICE_SLOT] = 0;
        header[H_MODE] = M_OBJECT_CHOICE;
        return false;
    }
    CounterPlacementState placement = {header, state.objects, state.stats, state.effects,
        {state.effects, state.objects, state.actions->subscriptions, header[H_SUBSCRIPTION_COUNT],
            state.slots, state.stats, header[H_ACTIVE],
            {state.actions->definitions, state.actions->definition_count, state.actions->colors,
                state.actions->search_definitions, state.actions->search_definition_count}},
        state.logs, state.tracing};
    int traces = 0, loyalty_events = 0;
    for (int slot = 1; slot < state.slots; ++slot) {
        int lifetime = state.actions->choice_options[slot];
        if (lifetime >= 0) {
            continue;
        }
        if (lifetime == (-2147483647 - 1) ||
            !live_source(state.objects, slot, -lifetime, state.slots)) {
            fail(header, ERR_STALE);
            return false;
        }
        const int *object = state.objects + slot * OBJECT_WORDS;
        const int *stat = state.stats + slot * STAT_WORDS;
        bool loyalty_walker = false;
        if (object[F_LOYALTY] > 0) {
            // Loyalty counters may remain on a nonwalker. Placement is legal,
            // but the planeswalker occurrence requires current type knowledge.
            if (stat[STAT_INCARNATION] != -lifetime || stat[STAT_TYPES] < 0) {
                fail(header, ERR_UNKNOWN);
                return false;
            }
            loyalty_walker = (stat[STAT_TYPES] & TYPE_PLANESWALKER) != 0;
            if (loyalty_walker && (object[F_CREATURE] < 0 || object[F_CONTROLLER] < 0 ||
                                      object[F_CONTROLLER] >= PLAYER_COUNT)) {
                fail(header, ERR_UNKNOWN);
                return false;
            }
        }
        for (int field = F_COUNTERS; field <= F_FINALITY_COUNTERS; ++field) {
            if (object[field] < 0) {
                fail(header, ERR_UNKNOWN);
                return false;
            }
            if (object[field] > 0) {
                if (!place_effect_counter(placement, slot, -lifetime, field, 1, frame[FR_INSTANCE],
                        frame[FR_EVENT_GROUP], false)) {
                    return false;
                }
                ++traces;
                loyalty_events += field == F_LOYALTY && loyalty_walker;
            }
        }
    }
    for (int player = 0; player < PLAYER_COUNT; ++player) {
        if (!(players & (1 << player))) {
            continue;
        }
        for (int kind = 0; kind < 5; ++kind) {
            int value = header[H_PLAYER_COUNTER0_POISON + player * 5 + kind];
            if (value < 0 || value == 2147483647) {
                fail(header, value < 0 ? ERR_UNKNOWN : ERR_CAPACITY);
                return false;
            }
            traces += value > 0;
        }
    }
    if (loyalty_events > EVENTS || (loyalty_events && header[H_BOUNDARY_GROUP] == 2147483647) ||
        (state.tracing && header[H_TRACE_COUNT] > TRACES - traces)) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    if (loyalty_events) {
        begin_turn_events(header, CONT_RESOLVE_EFFECT);
        ++header[H_BOUNDARY_GROUP];
    }
    for (int slot = 1; slot < state.slots; ++slot) {
        int lifetime = state.actions->choice_options[slot];
        if (lifetime >= 0) {
            continue;
        }
        const int *object = state.objects + slot * OBJECT_WORDS;
        for (int field = F_COUNTERS; field <= F_FINALITY_COUNTERS; ++field) {
            if (object[field] > 0 && !place_effect_counter(placement, slot, -lifetime, field, 1,
                                         frame[FR_INSTANCE], frame[FR_EVENT_GROUP])) {
                return false;
            }
            if (field == F_LOYALTY && object[field] > 0 &&
                (state.stats[slot * STAT_WORDS + STAT_TYPES] & TYPE_PLANESWALKER)) {
                publish_loyalty_change(*state.actions, slot, 1, frame[FR_CONTROLLER]);
            }
        }
    }
    for (int player = 0; player < PLAYER_COUNT; ++player) {
        for (int kind = 0; (players & (1 << player)) && kind < 5; ++kind) {
            int &value = header[H_PLAYER_COUNTER0_POISON + player * 5 + kind];
            if (value > 0) {
                ++value;
                trace(header, state.logs, T_COUNTER, -(player + 1), kind, frame[FR_INSTANCE], 1,
                    value, frame[FR_EVENT_GROUP], state.tracing);
            }
        }
    }
    --remaining;
    players = 0;
    header[H_CHOICE_SLOT] = 0;
    finish_resolution_choice(header);
    if (loyalty_events) {
        header[H_MODE] = M_MATCH;
    }
    return !remaining;
}
