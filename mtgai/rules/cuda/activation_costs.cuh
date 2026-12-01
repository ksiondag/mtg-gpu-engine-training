// Private metadata-reader dependency, shared with typed library searches.
__device__ const int *library_search_definition(const ActionState &state, int definition);

// CR702.177: exhaustion belongs to this ability on this permanent lifetime.
// Distinct printed ability identities occupy distinct descriptor-assigned bits.
__device__ bool validate_exhaust_activation(
    const ActionState &state, int slot, const int *ability) {
    int mask = ability[ACTIVATION_EXHAUST_MASK];
    if (!mask) {
        return true;
    }
    const int *history = state.turn_objects + slot * TURN_OBJECT_WORDS;
    if (mask < 0 || (mask & (mask - 1))) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    if (history[TO_EXHAUST_LIFETIME] != state.objects[slot * OBJECT_WORDS + F_INCARNATION] ||
        history[TO_EXHAUST_USED] < 0) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    if (history[TO_EXHAUST_USED] & mask) {
        fail(state.header, ERR_COMMAND);
        return false;
    }
    return true;
}

__device__ void commit_exhaust_activation(const ActionState &state, int slot, const int *ability) {
    if (ability[ACTIVATION_EXHAUST_MASK]) {
        state.turn_objects[slot * TURN_OBJECT_WORDS + TO_EXHAUST_USED] |=
            ability[ACTIVATION_EXHAUST_MASK];
    }
}

// Called only after ordinary target validation. The selected lifetime's current
// counters are sampled once before mana abilities/payment, never at resolution.
__device__ bool total_activation_mana_cost(
    const ActionState &state, const int *ability, const int *request, ManaCostView &cost) {
    int field = ability[ACTIVATION_TARGET_COUNTER_FIELD];
    int amount = ability[ACTIVATION_TARGET_COUNTER_REDUCTION];
    if (!amount && !field) {
        return true;
    }
    if (field != F_COUNTERS || amount <= 0 || !ability[ACTIVATION_TARGET_FILTER]) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    int slot = request[ANN_TARGET];
    if (!live_source(state.objects, slot, request[ANN_TARGET_INCARNATION], state.slots)) {
        fail(state.header, ERR_STALE);
        return false;
    }
    int counters = state.objects[slot * OBJECT_WORDS + field];
    if (counters < 0) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    return finalize_generic_mana_cost(state.header, cost, 0, (long long)counters * amount);
}

// Exact participants are nontarget cost choices, all checked before any payment.
__device__ bool validate_selected_tap_shape(const ActionState &state, const int *ability) {
    if (ability[ACTIVATION_SELECTED_TAP_TYPES] != TYPE_ARTIFACT ||
        ability[ACTIVATION_SELECTED_TAP_COUNT] != 2) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    return true;
}

// Shared independent participant check. There is no tap symbol here, so this
// deliberately does not require a creature to have been controlled since untap.
// The ordinary caller has already validated the payment plan range/identities.
__device__ bool validate_selected_tap_participant(const ActionState &state, int source,
    const int *ability, int slot, int incarnation, const int *request, int player,
    const int *payments) {
    if (!validate_selected_tap_shape(state, ability)) {
        return false;
    }
    if (!live_source(state.objects, slot, incarnation, state.slots)) {
        fail(state.header, ERR_STALE);
        return false;
    }
    const int *obj = state.objects + slot * OBJECT_WORDS;
    const int *stats = state.stats + slot * STAT_WORDS;
    if (obj[F_CONTROLLER] < 0 || obj[F_TAPPED] < 0 || stats[STAT_INCARNATION] != incarnation ||
        stats[STAT_TYPES] < 0) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    if (obj[F_CONTROLLER] != player || obj[F_TAPPED] ||
        !(stats[STAT_TYPES] & ability[ACTIVATION_SELECTED_TAP_TYPES]) ||
        (slot == source && ability[ACTIVATION_TAP_COST])) {
        fail(state.header, ERR_COMMAND);
        return false;
    }
    for (int payment = 0; payment < request[ANN_PLAN_COUNT]; ++payment) {
        const int *mana = payments + (request[ANN_PLAN_START] + payment) * PAYMENT_SOURCE_WORDS;
        if (mana[PAY_SLOT] == slot) {
            fail(state.header, ERR_COMMAND);
            return false;
        }
    }
    return true;
}

__device__ bool validate_selected_tap_cost(const ActionState &state, int source, const int *ability,
    const int *request, int player, const int *payments) {
    int types = ability[ACTIVATION_SELECTED_TAP_TYPES];
    int count = ability[ACTIVATION_SELECTED_TAP_COUNT];
    if (!types && !count) {
        if (request[ANN_TAP_FIRST_SLOT] || request[ANN_TAP_FIRST_INCARNATION] ||
            request[ANN_TAP_SECOND_SLOT] || request[ANN_TAP_SECOND_INCARNATION]) {
            fail(state.header, ERR_COMMAND);
            return false;
        }
        return true;
    }
    if (!validate_selected_tap_shape(state, ability)) {
        return false;
    }
    int slots[2] = {request[ANN_TAP_FIRST_SLOT], request[ANN_TAP_SECOND_SLOT]};
    int incarnations[2] = {request[ANN_TAP_FIRST_INCARNATION], request[ANN_TAP_SECOND_INCARNATION]};
    if (slots[0] == slots[1]) {
        fail(state.header, ERR_COMMAND);
        return false;
    }
    for (int index = 0; index < count; ++index) {
        if (!validate_selected_tap_participant(state, source, ability, slots[index],
                incarnations[index], request, player, payments)) {
            return false;
        }
    }
    return true;
}

__device__ void commit_selected_tap_cost(
    const ActionState &state, const int *ability, const int *request, int player) {
    if (ability[ACTIVATION_SELECTED_TAP_COUNT]) {
        commit_source_tap(state, request[ANN_TAP_FIRST_SLOT], player);
        commit_source_tap(state, request[ANN_TAP_SECOND_SLOT], player);
    }
}

// The payment plan is already range/identity validated. A permanent cannot
// pay this tap-symbol cost and also tap for mana in the same announcement.
__device__ bool validate_activation_tap_cost(const ActionState &state, int slot, const int *ability,
    const int *request, int player, const int *payments) {
    int tap = ability[ACTIVATION_TAP_COST];
    if (!tap) {
        return true;
    }
    if (tap != 1 || ability[ACTIVATION_ZONE] != Z_BATTLEFIELD) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    if (!validate_source_tap_eligibility(
            state, slot, state.objects[slot * OBJECT_WORDS + F_INCARNATION], player)) {
        return false;
    }
    for (int index = 0; index < request[ANN_PLAN_COUNT]; ++index) {
        const int *source = payments + (request[ANN_PLAN_START] + index) * PAYMENT_SOURCE_WORDS;
        if (source[PAY_SLOT] == slot) {
            fail(state.header, ERR_COMMAND);
            return false;
        }
    }
    return true;
}

// Source-movement costs are fixed rule profiles, never provider-selected zones.
__device__ int source_move_cost_events(const int *ability) {
    if (ability[ACTIVATION_SOURCE_MOVE_TO] < 0) {
        return 0;
    }
    return (ability[ACTIVATION_ZONE] == Z_HAND &&
               ability[ACTIVATION_SOURCE_MOVE_TO] == Z_GRAVEYARD) ||
                   (ability[ACTIVATION_ZONE] == Z_BATTLEFIELD &&
                       ability[ACTIVATION_SOURCE_MOVE_TO] == Z_GRAVEYARD)
               ? 2
               : 1;
}

__device__ bool validate_source_move_cost(const ActionState &state, int slot, const int *ability,
    int payment_departures, int disclosed_creature) {
    int destination = ability[ACTIVATION_SOURCE_MOVE_TO];
    if (destination < 0) {
        return true;
    }
    const int *obj = state.objects + slot * OBJECT_WORDS;
    int origin = ability[ACTIVATION_ZONE];
    bool discard = origin == Z_HAND && destination == Z_GRAVEYARD;
    bool exile = (origin == Z_HAND || origin == Z_GRAVEYARD || origin == Z_BATTLEFIELD) &&
                 destination == Z_EXILE;
    bool sacrifice = origin == Z_BATTLEFIELD && destination == Z_GRAVEYARD;
    if (!discard && !exile && !sacrifice) {
        fail(state.header, ERR_UNSUPPORTED);
        return false;
    }
    if (discard && !preflight_discard_history(state, obj[F_OWNER], 1)) {
        return false;
    }
    // A validated public hand announcement may supply this face locally.
    // Preflight must not publish it in the mutable object before costs succeed.
    int creature = obj[F_CREATURE];
    if (origin == Z_HAND && disclosed_creature >= 0) {
        if ((disclosed_creature != 0 && disclosed_creature != 1) ||
            (creature >= 0 && creature != disclosed_creature)) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
        creature = disclosed_creature;
    }
    if (obj[F_ZONE] != origin || obj[F_TOKEN] < 0 ||
        ((origin == Z_HAND || origin == Z_GRAVEYARD) && obj[F_TOKEN] != 0) || creature < 0) {
        fail(state.header, creature < 0 || obj[F_TOKEN] < 0 ? ERR_UNKNOWN : ERR_COMMAND);
        return false;
    }
    if (sacrifice && (obj[F_OWNER] < 0 || obj[F_OWNER] >= PLAYER_COUNT)) {
        fail(state.header, obj[F_OWNER] < 0 ? ERR_UNKNOWN : ERR_COMMAND);
        return false;
    }
    if (!validate_zone_movement(state.header, obj, destination, state.source_info)) {
        return false;
    }
    int needed = required_departure_facts(*state.source_info, slot);
    if (needed > SOURCE_FACTS - payment_departures) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    return preflight_source_fact_space(*state.source_info, needed + payment_departures);
}

__device__ void commit_source_move_cost(
    const ActionState &state, int slot, const int *ability, const int *frame) {
    int destination = ability[ACTIVATION_SOURCE_MOVE_TO];
    if (destination < 0) {
        return;
    }
    if (ability[ACTIVATION_ZONE] == Z_BATTLEFIELD && destination == Z_GRAVEYARD) {
        commit_sacrifice(state.header, state.objects, state.events, slot, frame[FR_CONTROLLER],
            ability[ACTIVATION_ABILITY], frame[FR_INSTANCE], state.logs, state.tracing,
            state.source_info);
    } else {
        move_object(state.header, state.objects, state.events, slot, destination,
            state.header[H_BOUNDARY_GROUP], state.logs, state.tracing, state.source_info);
        int *event = state.events + (state.header[H_EVENT_COUNT] - 1) * EVENT_WORDS;
        event[E_TURN_STEP] = state.header[H_TURN_STEP];
        event[E_TURN] = state.header[H_TURN];
    }
    if (ability[ACTIVATION_ZONE] == Z_HAND && destination == Z_GRAVEYARD) {
        publish_discard(state, slot, frame[FR_CONTROLLER], frame[FR_INSTANCE]);
    }
    trace(state.header, state.logs, T_SOURCE_MOVE_COST, slot, frame[FR_INCARNATION],
        frame[FR_INSTANCE], destination, state.objects[slot * OBJECT_WORDS + F_INCARNATION],
        state.header[H_BOUNDARY_GROUP], state.tracing);
}

// Announcement cost choices are distinct from targets and resolution choices.
// Validate exact current types/control and all later payment overlap before commit.
__device__ bool validate_selected_sacrifice(const ActionState &state, int source, int types,
    bool exclude_source, const int *request, int player, const int *payments,
    int &payment_departures) {
    int slot = request[ANN_SACRIFICE_SLOT];
    int incarnation = request[ANN_SACRIFICE_INCARNATION];
    if (!types) {
        if (slot || incarnation) {
            fail(state.header, ERR_COMMAND);
            return false;
        }
        return true;
    }
    int permanent = TYPE_ARTIFACT | TYPE_CREATURE | TYPE_ENCHANTMENT | TYPE_LAND |
                    TYPE_PLANESWALKER | TYPE_BATTLE;
    if (types < 0 || (types & ~permanent)) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    if (!live_source(state.objects, slot, incarnation, state.slots)) {
        fail(state.header, ERR_STALE);
        return false;
    }
    const int *obj = state.objects + slot * OBJECT_WORDS;
    const int *stats = state.stats + slot * STAT_WORDS;
    if (obj[F_CONTROLLER] < 0 || obj[F_TOKEN] < 0 || obj[F_CREATURE] < 0 ||
        stats[STAT_INCARNATION] != incarnation || stats[STAT_TYPES] < 0) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    if (obj[F_CONTROLLER] != player || !(stats[STAT_TYPES] & types) ||
        (slot == source && exclude_source)) {
        fail(state.header, ERR_COMMAND);
        return false;
    }
    // Mana abilities are committed before this cost. A tap-only mana source
    // remains available to sacrifice; a source already sacrificed does not.
    for (int index = 0; index < request[ANN_PLAN_COUNT]; ++index) {
        const int *payment = payments + (request[ANN_PLAN_START] + index) * PAYMENT_SOURCE_WORDS;
        if (payment[PAY_SLOT] == slot) {
            const int *mana = resolve_activated_ability(state, slot, payment[PAY_ABILITY], player);
            if (mana[ACTIVATION_SACRIFICE]) {
                fail(state.header, ERR_COMMAND);
                return false;
            }
        }
    }
    if (incarnation >= 2147483646) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    if (!validate_zone_movement(state.header, obj, Z_GRAVEYARD, state.source_info)) {
        return false;
    }
    int needed = required_departure_facts(*state.source_info, slot);
    if (needed > SOURCE_FACTS - payment_departures) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    payment_departures += needed;
    return preflight_source_fact_space(*state.source_info, payment_departures);
}

__device__ bool validate_selected_sacrifice_cost(const ActionState &state, int source,
    const int *ability, const int *request, int player, const int *payments,
    int &payment_departures) {
    if (ability[ACTIVATION_SELECTED_OTHER_GRAVEYARD_CREATURE_EXILE]) {
        return true; // The exclusive selected-movement participant is checked below.
    }
    return validate_selected_sacrifice(state, source, ability[ACTIVATION_SELECTED_SACRIFICE_TYPES],
        ability[ACTIVATION_SOURCE_MOVE_TO] >= 0 || ability[ACTIVATION_SELECTED_SACRIFICE_OTHER],
        request, player, payments, payment_departures);
}

__device__ void commit_selected_sacrifice_cost(
    const ActionState &state, const int *ability, const int *request, int player, int instance) {
    if (!ability[ACTIVATION_SELECTED_SACRIFICE_TYPES]) {
        return;
    }
    int slot = request[ANN_SACRIFICE_SLOT];
    commit_sacrifice(state.header, state.objects, state.events, slot, player,
        ability[ACTIVATION_ABILITY], instance, state.logs, state.tracing, state.source_info);
}

// Explicit hand-card selection; neither a target nor a sacrifice/permanent cost.
__device__ bool validate_selected_discard_cost(const ActionState &state, int selected_discard,
    const int *request, int player, int payment_departures, DiscardPlan &plan) {
    int slot = request[ANN_DISCARD_SLOT];
    int incarnation = request[ANN_DISCARD_INCARNATION];
    if (!selected_discard) {
        if (slot || incarnation) {
            fail(state.header, ERR_COMMAND);
            return false;
        }
        return true;
    }
    if (selected_discard != SELECTED_DISCARD_CARD &&
        selected_discard != SELECTED_DISCARD_LEGENDARY_CARD) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    if (slot <= 0 || slot >= state.slots || incarnation <= 0 ||
        state.objects[slot * OBJECT_WORDS + F_INCARNATION] != incarnation) {
        fail(state.header, ERR_STALE);
        return false;
    }
    const int *obj = state.objects + slot * OBJECT_WORDS;
    if (selected_discard == SELECTED_DISCARD_LEGENDARY_CARD &&
        obj[F_SPELL_COPY] == COPY_KIND_CARD) {
        fail(state.header, ERR_COMMAND);
        return false;
    }
    if (obj[F_TOKEN] != 0 || (obj[F_SPELL_COPY] != -1 && obj[F_SPELL_COPY] != COPY_KIND_NONE &&
                                 obj[F_SPELL_COPY] != COPY_KIND_CARD)) {
        fail(state.header, obj[F_TOKEN] < 0 ? ERR_UNKNOWN : ERR_COMMAND);
        return false;
    }
    if (!prepare_discard(state, slot, player, plan)) {
        // The unconsumed ANNOUNCE command is the existing retry continuation.
        // Resolution's PUBLIC_MOVE wait would execute a nonexistent frame.
        if (state.header[H_MODE] == M_PUBLIC_MOVE_OBSERVATION) {
            state.header[H_MODE] = M_ACTION_OBSERVATION;
        }
        return false;
    }
    // Recorded hidden-card roots leave copy-kind unprojected. A matched
    // public hand->graveyard disclosure supplies cardness at this transaction;
    // simulation without it must already represent an actual card.
    if (obj[F_SPELL_COPY] < 0 && !plan.observed) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    if (selected_discard == SELECTED_DISCARD_LEGENDARY_CARD) {
        const int *stats = state.stats + slot * STAT_WORDS;
        int legendary = stats[STAT_INCARNATION] == incarnation ? stats[STAT_LEGENDARY] : -1;
        if (legendary < 0) {
            // A contemporaneous disclosure supplies the current printed face;
            // otherwise a known changed face cannot borrow its original traits.
            if (!plan.observed && obj[F_DEFINITION] != obj[F_PRINTED_DEFINITION]) {
                fail(state.header, ERR_UNKNOWN);
                return false;
            }
            const int *printing = library_search_definition(state, plan.definition);
            legendary = printing ? printing[SEARCH_DEF_LEGENDARY] : -1;
        }
        if (legendary != 1) {
            fail(state.header, legendary < 0 ? ERR_UNKNOWN : ERR_COMMAND);
            return false;
        }
    }
    if (!validate_zone_movement(state.header, obj, Z_GRAVEYARD, state.source_info)) {
        return false;
    }
    int needed = required_departure_facts(*state.source_info, slot);
    if (needed > SOURCE_FACTS - payment_departures) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    return preflight_source_fact_space(*state.source_info, needed + payment_departures);
}

__device__ void commit_selected_discard_cost(
    const ActionState &state, const DiscardPlan &plan, int player, int instance) {
    // A matched contemporaneous public discard establishes a physical card,
    // without publishing any identity or cardness before complete preflight.
    int *obj = state.objects + plan.slot * OBJECT_WORDS;
    if (plan.observed && obj[F_SPELL_COPY] < 0) {
        obj[F_SPELL_COPY] = COPY_KIND_NONE;
    }
    commit_discard_movement(state, plan, player, instance);
}

// Reuses the selected-movement participant words, never target words. The
// typed activation row makes sacrifice and graveyard exile mutually exclusive.
__device__ bool validate_selected_graveyard_exile_cost(const ActionState &state, int source,
    const int *ability, const int *request, int player, int &payment_departures) {
    if (!ability[ACTIVATION_SELECTED_OTHER_GRAVEYARD_CREATURE_EXILE]) {
        return true;
    }
    int slot = request[ANN_SACRIFICE_SLOT];
    int incarnation = request[ANN_SACRIFICE_INCARNATION];
    if (ability[ACTIVATION_SELECTED_SACRIFICE_TYPES] ||
        ability[ACTIVATION_SELECTED_OTHER_GRAVEYARD_CREATURE_EXILE] != 1) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    if (slot <= 0 || slot >= state.slots || incarnation <= 0 ||
        state.objects[slot * OBJECT_WORDS + F_INCARNATION] != incarnation) {
        fail(state.header, ERR_STALE);
        return false;
    }
    int selected[FRAME_WORDS] = {};
    selected[FR_SOURCE] = source;
    selected[FR_INCARNATION] = state.objects[source * OBJECT_WORDS + F_INCARNATION];
    selected[FR_CONTROLLER] = player;
    selected[FR_TARGET_FILTER] = TARGET_FILTER_OWN_GRAVEYARD_OTHER_CREATURE_CARD;
    int legal = legal_target(selected, state.objects, slot, state.slots, state.stats,
        {state.definitions, state.definition_count, state.colors, state.search_definitions,
            state.search_definition_count});
    if (legal != 1) {
        fail(state.header, legal < 0 ? ERR_UNKNOWN : ERR_COMMAND);
        return false;
    }
    if (incarnation >= 2147483646) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    const int *object = state.objects + slot * OBJECT_WORDS;
    if (!validate_zone_movement(state.header, object, Z_EXILE, state.source_info)) {
        return false;
    }
    int needed = required_departure_facts(*state.source_info, slot);
    if (needed > SOURCE_FACTS - payment_departures) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    payment_departures += needed;
    return preflight_source_fact_space(*state.source_info, payment_departures);
}

__device__ void commit_selected_graveyard_exile_cost(
    const ActionState &state, const int *ability, const int *request) {
    if (!ability[ACTIVATION_SELECTED_OTHER_GRAVEYARD_CREATURE_EXILE]) {
        return;
    }
    move_object(state.header, state.objects, state.events, request[ANN_SACRIFICE_SLOT], Z_EXILE,
        state.header[H_BOUNDARY_GROUP], state.logs, state.tracing, state.source_info);
    int *event = state.events + (state.header[H_EVENT_COUNT] - 1) * EVENT_WORDS;
    event[E_TURN_STEP] = state.header[H_TURN_STEP];
    event[E_TURN] = state.header[H_TURN];
}
