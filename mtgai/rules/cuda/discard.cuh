// CR 701.9: effects and costs share public disclosure and hand-card movement.
// Public identity observations are separate from the player's slot choice.

__device__ bool prepare_discard_at(
    const ActionState &state, int slot, int player, DiscardPlan &plan, int observation_index) {
    int *header = state.header;
    if (!hand_card(state, slot, player)) {
        fail(header, ERR_STALE);
        return false;
    }
    if (!preflight_discard_history(state, player, 1)) {
        return false;
    }
    const int *object = state.objects + slot * OBJECT_WORDS;
    int definition = object[F_DEFINITION], creature = object[F_CREATURE];
    bool observed = observation_index < header[H_PUBLIC_MOVE_COUNT];
    if (observed) {
        const int *fact = state.public_move_observations + observation_index * PUBLIC_MOVE_WORDS;
        int destination = zone_movement_destination(header, object, Z_GRAVEYARD, state.source_info);
        if (destination < 0) {
            return false;
        }
        if (fact[PM_SLOT] != slot || fact[PM_INCARNATION] != object[F_INCARNATION] ||
            fact[PM_PLAYER] != player || fact[PM_FROM_ZONE] != Z_HAND ||
            fact[PM_TO_ZONE] != destination) {
            fail(header, ERR_STALE);
            return false;
        }
        if (fact[PM_DEFINITION] <= 0 || fact[PM_CREATURE] < 0 || fact[PM_CREATURE] > 1 ||
            (definition > 0 && definition != fact[PM_DEFINITION]) ||
            (creature >= 0 && creature != fact[PM_CREATURE])) {
            fail(header, ERR_COMMAND);
            return false;
        }
        definition = fact[PM_DEFINITION];
        creature = fact[PM_CREATURE];
    } else if (definition <= 0 || creature < 0) {
        header[H_MODE] = M_PUBLIC_MOVE_OBSERVATION;
        return false;
    }
    if (object[F_INCARNATION] <= 0 || object[F_INCARNATION] == 2147483647 ||
        required_subscriptions(state, slot, definition) >
            SUBSCRIPTIONS - header[H_SUBSCRIPTION_COUNT]) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    if (!preflight_source_fact_space(
            *state.source_info, required_departure_facts(*state.source_info, slot))) {
        return false;
    }
    plan = {slot, definition, creature, observed};
    return true;
}

__device__ bool prepare_discard(const ActionState &state, int slot, int player, DiscardPlan &plan) {
    return prepare_discard_at(state, slot, player, plan, state.header[H_PUBLIC_MOVE_INDEX]);
}

// Caller owns event-group setup; costs must preserve preceding mana/tap events.
__device__ bool commit_discard_movement(
    const ActionState &state, const DiscardPlan &plan, int player, int instance) {
    int *header = state.header;
    int event_start = header[H_EVENT_COUNT];
    move_object(header, state.objects, state.events, plan.slot, Z_GRAVEYARD,
        header[H_BOUNDARY_GROUP], state.logs, state.tracing, state.source_info);
    if (header[H_MODE] == M_ERROR) {
        return false;
    }
    int *object = state.objects + plan.slot * OBJECT_WORDS;
    object[F_DEFINITION] = object[F_PRINTED_DEFINITION] = plan.definition;
    object[F_CREATURE] = object[F_PRINTED_CREATURE] = plan.creature;
    int *event = state.events + event_start * EVENT_WORDS;
    event[E_CREATURE] = plan.creature;
    event[E_TURN_STEP] = header[H_TURN_STEP];
    event[E_TURN] = header[H_TURN];
    publish_discard(state, plan.slot, player, instance);
    header[H_PUBLIC_MOVE_INDEX] += plan.observed;
    bind_source_abilities(state, plan.slot);
    return header[H_MODE] != M_ERROR;
}

// Cleanup choices and public identities use the same atomic discard movement
// as effects/costs. The selected set must first equal the current hand excess.
__device__ void discard_to_limit(
    const ActionState &state, const int *selections, int selection_capacity, const int *command) {
    int *header = state.header;
    int start = command[DECL_CMD_START], count = command[DECL_CMD_COUNT];
    int player = header[H_ACTIVE];
    int limit = player_maximum_hand_size(state.source_info->effects, header, state.objects,
        state.subscriptions, state.slots, player);
    if (header[H_MODE] == M_ERROR) {
        return;
    }
    int hand = 0;
    for (int slot = 1; slot < state.slots; ++slot) {
        hand += hand_card(state, slot, player);
    }
    if (!header[H_TURN_CYCLE] || command[DECL_CMD_PLAYER] != player || limit < 0 || count <= 0 ||
        count != hand - limit || start < 0 || start > selection_capacity ||
        count > selection_capacity - start) {
        fail(header, ERR_COMMAND);
        return;
    }
    if (!preflight_discard_history(state, player, count)) {
        return;
    }
    if (count > EVENTS / 2) {
        fail(header, ERR_CAPACITY);
        return;
    }
    DiscardPlan plan[EVENTS / 2];
    int consumed = 0, subscriptions_needed = 0, facts_needed = 0;
    for (int index = 0; index < count; ++index) {
        const int *choice = selections + (start + index) * SELECTION_WORDS;
        int slot = choice[SEL_SLOT];
        if (!source_in_zone(state.objects, slot, choice[SEL_INCARNATION], state.slots, Z_HAND)) {
            fail(header, ERR_STALE);
            return;
        }
        for (int prior = 0; prior < index; ++prior) {
            if (plan[prior].slot == slot) {
                fail(header, ERR_COMMAND);
                return;
            }
        }
        if (!prepare_discard_at(
                state, slot, player, plan[index], header[H_PUBLIC_MOVE_INDEX] + consumed)) {
            if (header[H_MODE] == M_PUBLIC_MOVE_OBSERVATION) {
                header[H_MODE] = M_TURN_ACTION;
            }
            return;
        }
        consumed += plan[index].observed;
        subscriptions_needed += required_subscriptions(state, slot, plan[index].definition);
        facts_needed += required_departure_facts(*state.source_info, slot);
    }
    if (subscriptions_needed > SUBSCRIPTIONS - header[H_SUBSCRIPTION_COUNT]) {
        fail(header, ERR_CAPACITY);
        return;
    }
    if (!preflight_source_fact_space(*state.source_info, facts_needed)) {
        return;
    }
    begin_turn_events(header, CONT_CLEANUP);
    for (int index = 0; index < count; ++index) {
        if (!commit_discard_movement(state, plan[index], player, 0)) {
            return;
        }
    }
    if (header[H_MODE] != M_ERROR) {
        publish_discard_group(state, 0, player);
        header[H_MODE] = M_MATCH;
    }
}

__device__ bool commit_discard(const ActionState &state, const DiscardPlan &plan, int player) {
    begin_turn_events(state.header, CONT_RESOLVE_EFFECT);
    bool committed = commit_discard_movement(state, plan, player,
        state.stack[(state.header[H_STACK_COUNT] - 1) * FRAME_WORDS + FR_INSTANCE]);
    if (committed) {
        state.header[H_MODE] = M_MATCH;
    }
    return committed;
}

__device__ void apply_discard_choice(const ActionState &state, const int *command) {
    int *header = state.header;
    if ((header[H_CHOICE_KIND] != CHOICE_KIND_OPTIONAL_DISCARD &&
            header[H_CHOICE_KIND] != CHOICE_KIND_MANDATORY_DISCARD &&
            header[H_CHOICE_KIND] != CHOICE_KIND_REVEALED_HAND_DISCARD &&
            header[H_CHOICE_KIND] != CHOICE_KIND_GROUPED_DISCARD) ||
        command[C_KIND] != CMD_CHOOSE_OBJECT ||
        !resolution_choice_identity(
            state, command[OBJECT_CHOICE_CMD_PLAYER], command[OBJECT_CHOICE_CMD_REQUEST])) {
        fail(header, ERR_COMMAND);
        return;
    }
    int slot = command[OBJECT_CHOICE_CMD_SLOT];
    if (slot == 0) {
        if (header[H_CHOICE_KIND] != CHOICE_KIND_OPTIONAL_DISCARD ||
            command[OBJECT_CHOICE_CMD_INCARNATION] != 0) {
            fail(header, ERR_COMMAND);
            return;
        }
    } else if (!hand_card(state, slot,
                   header[H_CHOICE_KIND] == CHOICE_KIND_REVEALED_HAND_DISCARD
                       ? header[H_CHOICE_FILTER]
                       : header[H_CHOICE_PLAYER]) ||
               !state.choice_options[slot] ||
               command[OBJECT_CHOICE_CMD_INCARNATION] != state.choice_options[slot] ||
               state.objects[slot * OBJECT_WORDS + F_INCARNATION] != state.choice_options[slot]) {
        fail(header, ERR_STALE);
        return;
    }
    header[H_CHOICE_ANSWER] = slot;
    ++header[H_COMMAND];
    header[H_MODE] = M_RESOLVE;
}

// Optional and mandatory choices share membership, public disclosure,
// lifetime checks and movement. A provider never supplies eligibility.
__device__ bool effect_discard(const EffectState &state, int player, bool optional) {
    int *header = state.header;
    const int *frame = effect_frame(state);
    int kind = optional ? CHOICE_KIND_OPTIONAL_DISCARD : CHOICE_KIND_MANDATORY_DISCARD;
    if (player < 0 || player >= PLAYER_COUNT) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    if (!header[H_CHOICE_KIND]) {
        int count = 0;
        for (int slot = 1; slot < state.slots; ++slot) {
            bool member = hand_card(*state.actions, slot, player);
            state.actions->choice_options[slot] =
                member ? state.objects[slot * OBJECT_WORDS + F_INCARNATION] : 0;
            count += member;
        }
        if (!count) {
            header[H_VALUE] = 0;
            return true;
        }
        begin_resolution_choice(*state.actions, kind, player, frame[FR_INSTANCE], frame[FR_SOURCE],
            frame[FR_INCARNATION]);
        return false;
    }
    if (header[H_CHOICE_KIND] != kind || header[H_CHOICE_FRAME] != frame[FR_INSTANCE] ||
        header[H_CHOICE_PLAYER] != player || header[H_CHOICE_SUBJECT] != frame[FR_SOURCE] ||
        header[H_CHOICE_SUBJECT_INCARNATION] != frame[FR_INCARNATION] ||
        header[H_CHOICE_ANSWER] < 0) {
        fail(header, ERR_STALE);
        return false;
    }
    int slot = header[H_CHOICE_ANSWER];
    if (slot) {
        DiscardPlan plan;
        if (!prepare_discard(*state.actions, slot, player, plan) ||
            !commit_discard(*state.actions, plan, player)) {
            return false;
        }
    }
    header[H_VALUE] = slot != 0;
    finish_resolution_choice(header);
    return true;
}

__device__ bool effect_may_discard(const EffectState &state) {
    return effect_discard(state, effect_frame(state)[FR_CONTROLLER], true);
}

__device__ bool effect_discard_opponent(const EffectState &state) {
    return effect_discard(state, 1 - effect_frame(state)[FR_CONTROLLER], false);
}

// CR 608.2c and 609.3: mandatory controller discard follows the draw even when
// the draw was impossible. Existing choice/public movement observations apply.
__device__ bool effect_discard_controller(const EffectState &state) {
    return effect_discard(state, effect_frame(state)[FR_CONTROLLER], false);
}

// Unknown partial-root history cannot become a fabricated known count.
__device__ bool effect_read_controller_discard_history(const EffectState &state) {
    int player = effect_frame(state)[FR_CONTROLLER];
    int count = state.header[H_CARDS_DISCARDED0 + player];
    if (count < 0) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    state.header[H_VALUE] = count;
    return true;
}

// CR101.4/608.2e: collect every option before any selected player acts.
// Order zero starts a fresh mask; later options preserve earlier public choices.
// The accumulator survives event matching and ordinary one-card draw waits.
__device__ bool effect_may_player_apnap(const EffectState &state, int order, int reserved) {
    int *header = state.header;
    const int *frame = effect_frame(state);
    if (order < 0 || order >= PLAYER_COUNT || reserved || header[H_ACTIVE] < 0 ||
        header[H_ACTIVE] >= PLAYER_COUNT) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    int player = (header[H_ACTIVE] + order) % PLAYER_COUNT;
    if (!header[H_CHOICE_KIND]) {
        if (!order) {
            header[H_VALUE] = 0;
        }
        begin_resolution_choice(*state.actions, CHOICE_KIND_MAY, player, frame[FR_INSTANCE],
            frame[FR_SOURCE], frame[FR_INCARNATION]);
        return false;
    }
    if (header[H_CHOICE_KIND] != CHOICE_KIND_MAY || header[H_CHOICE_PLAYER] != player ||
        header[H_CHOICE_FRAME] != frame[FR_INSTANCE] ||
        header[H_CHOICE_SUBJECT] != frame[FR_SOURCE] ||
        header[H_CHOICE_SUBJECT_INCARNATION] != frame[FR_INCARNATION] ||
        header[H_CHOICE_ANSWER] < 0 || header[H_CHOICE_ANSWER] > 1 || header[H_VALUE] < 0 ||
        header[H_VALUE] >= (1 << PLAYER_COUNT)) {
        fail(header, ERR_STALE);
        return false;
    }
    if (header[H_CHOICE_ANSWER]) {
        header[H_VALUE] |= 1 << player;
    }
    finish_resolution_choice(header);
    return true;
}

// Entire selected hands are one simultaneous transaction, including cards from
// both players. Disclosures may arrive in any order; preflight all of them and
// every undisclosed member before publishing any movement or discard history.
__device__ bool discard_hand_member(
    const EffectState &state, int slot, int selected, bool physical_only) {
    if (slot <= 0 || slot >= state.slots) {
        return false;
    }
    const int *object = state.objects + slot * OBJECT_WORDS;
    if (object[F_ZONE] != Z_HAND) {
        return false;
    }
    if (physical_only && (object[F_TOKEN] == 1 || object[F_SPELL_COPY] > COPY_KIND_NONE)) {
        return false;
    }
    int player = object[F_OWNER];
    return player >= 0 && player < PLAYER_COUNT && (selected & (1 << player));
}

__device__ bool discard_selected_hands(const EffectState &state, int selected, bool physical_only) {
    int *header = state.header;
    if (selected < 0 || selected >= (1 << PLAYER_COUNT)) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    if (!selected) {
        return true;
    }
    int counts[PLAYER_COUNT] = {};
    int total = 0;
    for (int slot = 1; slot < state.slots; ++slot) {
        const int *object = state.objects + slot * OBJECT_WORDS;
        if (object[F_ZONE] != Z_HAND) {
            continue;
        }
        int player = object[F_OWNER];
        if (player < 0 || player >= PLAYER_COUNT) {
            fail(header, ERR_UNKNOWN);
            return false;
        }
        if (discard_hand_member(state, slot, selected, physical_only)) {
            ++counts[player];
            ++total;
        }
    }
    if (total > EVENTS / 2 || (total && header[H_BOUNDARY_GROUP] == 2147483647)) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    for (int player = 0; player < PLAYER_COUNT; ++player) {
        if (!preflight_discard_history(*state.actions, player, counts[player])) {
            return false;
        }
    }
    if (!total) {
        return true;
    }
    DiscardPlan plans[EVENTS / 2];
    int count = 0, subscriptions = 0, facts = 0;
    // Input rows prescribe public identities, never a private optional answer.
    for (int index = header[H_PUBLIC_MOVE_INDEX]; index < header[H_PUBLIC_MOVE_COUNT]; ++index) {
        const int *fact = state.actions->public_move_observations + index * PUBLIC_MOVE_WORDS;
        int slot = fact[PM_SLOT], player = fact[PM_PLAYER];
        if (player < 0 || player >= PLAYER_COUNT || !(selected & (1 << player)) ||
            !discard_hand_member(state, slot, selected, physical_only)) {
            break;
        }
        if (count >= total) {
            fail(header, ERR_COMMAND);
            return false;
        }
        for (int previous = 0; previous < count; ++previous) {
            if (plans[previous].slot == slot) {
                fail(header, ERR_COMMAND);
                return false;
            }
        }
        if (!prepare_discard_at(*state.actions, slot, player, plans[count], index)) {
            return false;
        }
        ++count;
    }
    for (int slot = 1; slot < state.slots; ++slot) {
        if (!discard_hand_member(state, slot, selected, physical_only)) {
            continue;
        }
        int player = state.objects[slot * OBJECT_WORDS + F_OWNER];
        bool planned = false;
        for (int previous = 0; previous < count; ++previous) {
            planned |= plans[previous].slot == slot;
        }
        if (!planned && !prepare_discard_at(*state.actions, slot, player, plans[count],
                            header[H_PUBLIC_MOVE_COUNT])) {
            return false;
        }
        count += !planned;
    }
    for (int index = 0; index < count; ++index) {
        int slot = plans[index].slot;
        const int *object = state.objects + slot * OBJECT_WORDS;
        if (physical_only && (object[F_TOKEN] != 0 || object[F_SPELL_COPY] != COPY_KIND_NONE) &&
            !plans[index].observed) {
            fail(header, ERR_UNKNOWN);
            return false;
        }
        subscriptions += required_subscriptions(*state.actions, slot, plans[index].definition);
        facts += required_departure_facts(*state.actions->source_info, slot);
        if (!validate_zone_movement(header, state.objects + slot * OBJECT_WORDS, Z_GRAVEYARD,
                state.actions->source_info)) {
            return false;
        }
    }
    if (subscriptions > SUBSCRIPTIONS - header[H_SUBSCRIPTION_COUNT]) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    if (!preflight_source_fact_space(*state.actions->source_info, facts)) {
        return false;
    }
    for (int index = 0; index < count; ++index) {
        if (!retain_departing_source(*state.actions->source_info, plans[index].slot)) {
            return false;
        }
    }
    begin_turn_events(header, CONT_RESOLVE_EFFECT);
    ++header[H_BOUNDARY_GROUP];
    for (int index = 0; index < count; ++index) {
        int *object = state.objects + plans[index].slot * OBJECT_WORDS;
        int player = object[F_OWNER];
        if (physical_only && plans[index].observed) {
            object[F_TOKEN] = 0;
            object[F_SPELL_COPY] = COPY_KIND_NONE;
        }
        if (!commit_discard_movement(
                *state.actions, plans[index], player, effect_frame(state)[FR_INSTANCE])) {
            return false;
        }
    }
    for (int player = 0; player < PLAYER_COUNT; ++player) {
        publish_discard_group(*state.actions, 0, player);
    }
    header[H_MODE] = M_MATCH;
    return true;
}

// Preserve the optional wheel's selected-mask and historical hand contract.
__device__ bool effect_discard_chosen_hands(const EffectState &state, int first, int second) {
    if (first || second) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    return discard_selected_hands(state, state.header[H_VALUE], false);
}

// CR701.8/109.1: discarding a hand moves every physical card simultaneously.
// Unknown cardness needs its contemporaneous public discard observation; it is
// committed only after the complete group has passed preflight.
__device__ bool effect_discard_controller_hand(const EffectState &state) {
    int controller = effect_frame(state)[FR_CONTROLLER];
    if (controller < 0 || controller >= PLAYER_COUNT) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    return discard_selected_hands(state, 1 << controller, true);
}

// CR121.2/121.2c: selected players draw individually, in APNAP order.
// Failed draws only latch H_FAILED_DRAW; the existing whole-frame SBA boundary
// permits the other player to finish all their draws before either loss.
__device__ bool effect_draw_chosen_player_apnap(const EffectState &state, int order, int reserved) {
    int *header = state.header;
    if (order < 0 || order >= PLAYER_COUNT || reserved || header[H_ACTIVE] < 0 ||
        header[H_ACTIVE] >= PLAYER_COUNT || header[H_VALUE] < 0 ||
        header[H_VALUE] >= (1 << PLAYER_COUNT)) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    int player = (header[H_ACTIVE] + order) % PLAYER_COUNT;
    if (!(header[H_VALUE] & (1 << player))) {
        return true;
    }
    bool completed = draw_card_for(*state.actions, player, CONT_RESOLVE_EFFECT);
    if (!completed && header[H_MODE] != M_ERROR) {
        header[H_MODE] = M_EFFECT_DRAW;
    }
    return completed;
}

// CR 701.20: a public reveal does not move a card. Public movement input rows
// with HAND -> HAND are event-time identity facts, not selection permissions.
// The entire hand is preflighted before any identity/event is committed.
__device__ bool effect_reveal_target_hand(const EffectState &state) {
    int *header = state.header;
    const int *frame = effect_frame(state);
    int player = target_player(frame[FR_TARGET]);
    if (player < 0) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    int start = header[H_PUBLIC_MOVE_INDEX], end = start;
    while (end < header[H_PUBLIC_MOVE_COUNT]) {
        const int *fact = state.actions->public_move_observations + end * PUBLIC_MOVE_WORDS;
        if (fact[PM_FROM_ZONE] != Z_HAND || fact[PM_TO_ZONE] != Z_HAND) {
            break;
        }
        int slot = fact[PM_SLOT];
        if (!hand_card(*state.actions, slot, player) || fact[PM_PLAYER] != player ||
            fact[PM_INCARNATION] != state.objects[slot * OBJECT_WORDS + F_INCARNATION]) {
            fail(header, ERR_STALE);
            return false;
        }
        const int *object = state.objects + slot * OBJECT_WORDS;
        if (fact[PM_DEFINITION] <= 0 || fact[PM_CREATURE] < 0 || fact[PM_CREATURE] > 1 ||
            (object[F_DEFINITION] > 0 && object[F_DEFINITION] != fact[PM_DEFINITION]) ||
            (object[F_CREATURE] >= 0 && object[F_CREATURE] != fact[PM_CREATURE])) {
            fail(header, ERR_COMMAND);
            return false;
        }
        for (int previous = start; previous < end; ++previous) {
            if (state.actions->public_move_observations[previous * PUBLIC_MOVE_WORDS + PM_SLOT] ==
                slot) {
                fail(header, ERR_COMMAND);
                return false;
            }
        }
        ++end;
    }
    int count = 0, subscriptions = 0;
    for (int slot = 1; slot < state.slots; ++slot) {
        if (!hand_card(*state.actions, slot, player)) {
            continue;
        }
        ++count;
        int definition = state.objects[slot * OBJECT_WORDS + F_DEFINITION];
        int creature = state.objects[slot * OBJECT_WORDS + F_CREATURE];
        for (int index = start; index < end; ++index) {
            const int *fact = state.actions->public_move_observations + index * PUBLIC_MOVE_WORDS;
            if (fact[PM_SLOT] == slot) {
                definition = fact[PM_DEFINITION];
                creature = fact[PM_CREATURE];
            }
        }
        if (definition <= 0 || creature < 0) {
            header[H_MODE] = M_PUBLIC_MOVE_OBSERVATION;
            return false;
        }
        subscriptions += required_subscriptions(*state.actions, slot, definition);
    }
    if (count > EVENTS || subscriptions > SUBSCRIPTIONS - header[H_SUBSCRIPTION_COUNT] ||
        (state.tracing && (header[H_TRACE_COUNT] < 0 || header[H_TRACE_COUNT] > TRACES - count))) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    if (!count) {
        return true;
    }
    begin_turn_events(header, CONT_RESOLVE_EFFECT);
    for (int index = start; index < end; ++index) {
        const int *fact = state.actions->public_move_observations + index * PUBLIC_MOVE_WORDS;
        int *object = state.objects + fact[PM_SLOT] * OBJECT_WORDS;
        object[F_DEFINITION] = object[F_PRINTED_DEFINITION] = fact[PM_DEFINITION];
        object[F_CREATURE] = object[F_PRINTED_CREATURE] = fact[PM_CREATURE];
        bind_source_abilities(*state.actions, fact[PM_SLOT]);
    }
    header[H_PUBLIC_MOVE_INDEX] = end;
    for (int slot = 1; slot < state.slots; ++slot) {
        if (hand_card(*state.actions, slot, player)) {
            int incarnation = state.objects[slot * OBJECT_WORDS + F_INCARNATION];
            state.actions->turn_objects[slot * TURN_OBJECT_WORDS + TO_CARD_PUBLIC_LIFETIME] =
                incarnation;
            turn_event(header, state.events, EV_CARD_REVEALED, slot, incarnation, player,
                state.objects[slot * OBJECT_WORDS + F_CREATURE]);
            trace(header, state.logs, T_REVEAL, slot, incarnation, frame[FR_INSTANCE], player,
                state.objects[slot * OBJECT_WORDS + F_DEFINITION], header[H_BOUNDARY_GROUP],
                state.tracing);
        }
    }
    header[H_MODE] = M_MATCH;
    return true;
}

// Draw observations can identify a hand face while its original library printing
// remains unknown. Query that known current face without overwriting its identity.
__device__ int known_hand_card_types(const ActionState &state, int slot) {
    int types = public_card_types_with_search_metadata(state, slot);
    const int *object = state.objects + slot * OBJECT_WORDS;
    if (types >= 0 || object[F_PRINTED_DEFINITION] >= 0 || object[F_DEFINITION] <= 0) {
        return types;
    }
    const int *printed = card_definition(state, object[F_DEFINITION]);
    if (printed) {
        return printed[CARD_TYPES];
    }
    int low = 0, high = state.search_definition_count;
    while (low < high) {
        int middle = low + (high - low) / 2;
        if (state.search_definitions[middle * SEARCH_DEFINITION_WORDS + SEARCH_DEF_DEFINITION] <
            object[F_DEFINITION]) {
            low = middle + 1;
        } else {
            high = middle;
        }
    }
    return low < state.search_definition_count &&
                   state.search_definitions[low * SEARCH_DEFINITION_WORDS +
                                            SEARCH_DEF_DEFINITION] == object[F_DEFINITION]
               ? state.search_definitions[low * SEARCH_DEFINITION_WORDS + SEARCH_DEF_TYPES]
               : -1;
}

// CR 701.9b: the resolving controller chooses; the targeted hand owner discards.
// Public identities remain known, but only this request exposes the revealed set.
__device__ bool effect_choose_target_hand_card(
    const EffectState &state, int selector, int linked_ability) {
    int *header = state.header;
    const int *frame = effect_frame(state);
    int owner = target_player(frame[FR_TARGET]), chooser = frame[FR_CONTROLLER];
    if (selector != REVEALED_HAND_SELECTOR_NONLAND_PERMANENT &&
        selector != REVEALED_HAND_SELECTOR_NONLAND) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    if (owner < 0 || chooser < 0 || chooser >= PLAYER_COUNT) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    if (!header[H_CHOICE_KIND]) {
        int count = 0;
        for (int slot = 1; slot < state.slots; ++slot) {
            bool member = hand_card(*state.actions, slot, owner);
            if (member) {
                int types = known_hand_card_types(*state.actions, slot);
                if (types < 0) {
                    fail(header, ERR_UNKNOWN);
                    return false;
                }
                int permanent = TYPE_CREATURE | TYPE_ARTIFACT | TYPE_ENCHANTMENT |
                                TYPE_PLANESWALKER | TYPE_BATTLE;
                member = !(types & TYPE_LAND) &&
                         (selector == REVEALED_HAND_SELECTOR_NONLAND || (types & permanent));
            }
            state.actions->choice_options[slot] =
                member ? state.objects[slot * OBJECT_WORDS + F_INCARNATION] : 0;
            count += member;
        }
        if (!count) {
            return true;
        }
        header[H_CHOICE_FILTER] = owner;
        begin_resolution_choice(*state.actions, CHOICE_KIND_REVEALED_HAND_DISCARD, chooser,
            frame[FR_INSTANCE], frame[FR_SOURCE], frame[FR_INCARNATION]);
        return false;
    }
    if (header[H_CHOICE_KIND] != CHOICE_KIND_REVEALED_HAND_DISCARD ||
        header[H_CHOICE_FRAME] != frame[FR_INSTANCE] || header[H_CHOICE_PLAYER] != chooser ||
        header[H_CHOICE_FILTER] != owner || header[H_CHOICE_ANSWER] < 0) {
        fail(header, ERR_STALE);
        return false;
    }
    int slot = header[H_CHOICE_ANSWER];
    if (slot <= 0 || !hand_card(*state.actions, slot, owner) ||
        state.actions->choice_options[slot] != state.objects[slot * OBJECT_WORDS + F_INCARNATION]) {
        fail(header, ERR_STALE);
        return false;
    }
    if (linked_ability) {
        int available = -1;
        bool live = source_in_zone(
            state.objects, frame[FR_SOURCE], frame[FR_INCARNATION], state.slots, Z_BATTLEFIELD);
        for (int index = 0; index < EFFECTS; ++index) {
            if (!state.effects[index * EFFECT_WORDS + FX_ACTIVE]) {
                available = index;
                break;
            }
        }
        const int *object = state.objects + slot * OBJECT_WORDS;
        if ((live && available < 0) || object[F_INCARNATION] == 2147483647 ||
            header[H_BOUNDARY_GROUP] == 2147483647) {
            fail(header, ERR_CAPACITY);
            return false;
        }
        if (!validate_zone_movement(header, object, Z_EXILE, state.actions->source_info) ||
            !preflight_source_fact_space(*state.actions->source_info,
                required_departure_facts(*state.actions->source_info, slot))) {
            return false;
        }
        begin_turn_events(header, CONT_RESOLVE_EFFECT);
        ++header[H_BOUNDARY_GROUP];
        move_object(header, state.objects, state.events, slot, Z_EXILE, header[H_BOUNDARY_GROUP],
            state.logs, state.tracing, state.actions->source_info);
        if (header[H_MODE] == M_ERROR) {
            return false;
        }
        if (live) {
            int *link = state.effects + available * EFFECT_WORDS;
            for (int word = 0; word < EFFECT_WORDS; ++word) {
                link[word] = 0;
            }
            link[FX_ACTIVE] = 1;
            link[FX_KIND] = FX_KIND_LINKED_EXILE_CARD;
            link[FX_TARGET] = slot;
            link[FX_INCARNATION] = state.objects[slot * OBJECT_WORDS + F_INCARNATION];
            link[FX_POWER] = frame[FR_SOURCE];
            link[FX_TOUGHNESS] = frame[FR_INCARNATION];
            link[FX_KEYWORDS] = linked_ability;
        }
        header[H_MODE] = M_MATCH;
    } else {
        DiscardPlan plan;
        if (!prepare_discard(*state.actions, slot, owner, plan) ||
            !commit_discard(*state.actions, plan, owner)) {
            return false;
        }
    }
    finish_resolution_choice(header);
    for (int index = 0; index < state.slots; ++index) {
        state.actions->choice_options[index] = 0;
    }
    return true;
}

// CR701.9c: every current hand member has probability 1/count. Native play
// samples the existing per-game generator. Captured playback instead pauses at
// a separate environment observation frontier, never a player object choice.
__device__ void apply_random_discard_observation(const ActionState &state, const int *command) {
    int *header = state.header;
    int slot = command[OBJECT_CHOICE_CMD_SLOT];
    if (!header[H_CHANCE_RECORDING] ||
        (header[H_CHOICE_KIND] != CHOICE_KIND_RANDOM_DISCARD &&
            header[H_CHOICE_KIND] != CHOICE_KIND_RANDOM_DISCARD_GROUP) ||
        command[C_KIND] != CMD_OBSERVE_CHANCE ||
        !resolution_choice_identity(
            state, command[OBJECT_CHOICE_CMD_PLAYER], command[OBJECT_CHOICE_CMD_REQUEST]) ||
        !hand_card(state, slot, header[H_CHOICE_PLAYER]) || state.choice_options[slot] <= 0 ||
        state.choice_options[slot] != command[OBJECT_CHOICE_CMD_INCARNATION] ||
        state.objects[slot * OBJECT_WORDS + F_INCARNATION] != state.choice_options[slot]) {
        fail(header, ERR_STALE);
        return;
    }
    // No game transition or identity disclosure is prescribed by this command.
    // Resolution revalidates the support, then uses the common discard service.
    header[H_CHOICE_ANSWER] = slot;
    ++header[H_COMMAND];
    header[H_MODE] = M_RESOLVE;
}

__device__ bool effect_random_discard_controller(const EffectState &state) {
    int *header = state.header;
    const int *frame = effect_frame(state);
    int player = frame[FR_CONTROLLER], count = 0;
    if (player < 0 || player >= PLAYER_COUNT) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    for (int slot = 1; slot < state.slots; ++slot) {
        count += hand_card(*state.actions, slot, player);
    }
    if (!count) {
        return true;
    }
    unsigned int random = (unsigned int)header[H_SHUFFLE_RNG];
    int rank = 0;
    if (!shuffle_below(random, count, rank)) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    int selected = 0;
    if (header[H_CHANCE_RECORDING]) {
        if (!header[H_CHOICE_KIND]) {
            if (!begin_resolution_choice(*state.actions, CHOICE_KIND_RANDOM_DISCARD, player,
                    frame[FR_INSTANCE], frame[FR_SOURCE], frame[FR_INCARNATION])) {
                return false;
            }
            for (int slot = 1; slot < state.slots; ++slot) {
                state.actions->choice_options[slot] =
                    hand_card(*state.actions, slot, player)
                        ? state.objects[slot * OBJECT_WORDS + F_INCARNATION]
                        : 0;
            }
            header[H_MODE] = M_CHANCE_OBSERVATION;
            return false;
        }
        if (header[H_CHOICE_KIND] != CHOICE_KIND_RANDOM_DISCARD ||
            header[H_CHOICE_PLAYER] != player || header[H_CHOICE_FRAME] != frame[FR_INSTANCE] ||
            header[H_CHOICE_SUBJECT] != frame[FR_SOURCE] ||
            header[H_CHOICE_SUBJECT_INCARNATION] != frame[FR_INCARNATION] ||
            header[H_CHOICE_ANSWER] <= 0) {
            fail(header, ERR_STALE);
            return false;
        }
        for (int slot = 1; slot < state.slots; ++slot) {
            int member = hand_card(*state.actions, slot, player)
                             ? state.objects[slot * OBJECT_WORDS + F_INCARNATION]
                             : 0;
            if (state.actions->choice_options[slot] != member) {
                fail(header, ERR_STALE);
                return false;
            }
        }
        selected = header[H_CHOICE_ANSWER];
    } else {
        for (int slot = 1; slot < state.slots; ++slot) {
            if (hand_card(*state.actions, slot, player) && rank-- == 0) {
                selected = slot;
                break;
            }
        }
    }
    DiscardPlan plan;
    if (header[H_BOUNDARY_GROUP] == 2147483647) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    if (!prepare_discard(*state.actions, selected, player, plan) ||
        !validate_zone_movement(header, state.objects + selected * OBJECT_WORDS, Z_GRAVEYARD,
            state.actions->source_info)) {
        return false;
    }
    // Sampling state and the zone/event transition commit together; disclosure
    // waits or failed preflight cannot consume another random sample.
    header[H_SHUFFLE_RNG] = (int)random;
    ++header[H_BOUNDARY_GROUP];
    if (!commit_discard(*state.actions, plan, player)) {
        return false;
    }
    if (header[H_CHANCE_RECORDING]) {
        finish_resolution_choice(header);
    }
    return true;
}

// CR701.9/608.2c: collect one bounded set before any movement or event matching.
// The first member stays in hand while the second answer/public disclosure waits.
__device__ bool group_discard_member(
    const ActionState &state, int slot, int player, bool physical_only) {
    if (!hand_card(state, slot, player)) {
        return false;
    }
    const int *object = state.objects + slot * OBJECT_WORDS;
    return !physical_only || (object[F_TOKEN] == 0 && object[F_SPELL_COPY] == COPY_KIND_NONE);
}

__device__ bool effect_discard_player_group(
    const EffectState &state, int amount, int player, bool physical_only) {
    int *header = state.header;
    int *frame = effect_frame(state);
    if (amount < 1 || amount > 2 || player < 0 || player >= PLAYER_COUNT) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    if (physical_only) {
        for (int slot = 1; slot < state.slots; ++slot) {
            const int *object = state.objects + slot * OBJECT_WORDS;
            if (hand_card(*state.actions, slot, player) &&
                (object[F_TOKEN] < 0 || object[F_SPELL_COPY] < 0)) {
                fail(header, ERR_UNKNOWN);
                return false;
            }
        }
    }
    int first = frame[GROUP_CHOICE_FIRST_SLOT];
    int first_incarnation = frame[GROUP_CHOICE_FIRST_INCARNATION];
    if (first && (!group_discard_member(*state.actions, first, player, physical_only) ||
                     state.objects[first * OBJECT_WORDS + F_INCARNATION] != first_incarnation)) {
        fail(header, ERR_STALE);
        return false;
    }
    if (!header[H_CHOICE_KIND]) {
        int count = 0;
        for (int slot = 1; slot < state.slots; ++slot) {
            bool member =
                group_discard_member(*state.actions, slot, player, physical_only) && slot != first;
            state.actions->choice_options[slot] =
                member ? state.objects[slot * OBJECT_WORDS + F_INCARNATION] : 0;
            count += member;
        }
        if (!count && !first) {
            frame[FR_EFFECT_DISCARD_NONLAND_COUNT] = 0;
            return true;
        }
        if (!count) {
            fail(header, ERR_STALE);
            return false;
        }
        begin_resolution_choice(*state.actions, CHOICE_KIND_GROUPED_DISCARD, player,
            frame[FR_INSTANCE], frame[FR_SOURCE], frame[FR_INCARNATION]);
        return false;
    }
    if (header[H_CHOICE_KIND] != CHOICE_KIND_GROUPED_DISCARD ||
        header[H_CHOICE_FRAME] != frame[FR_INSTANCE] || header[H_CHOICE_PLAYER] != player ||
        header[H_CHOICE_SUBJECT] != frame[FR_SOURCE] ||
        header[H_CHOICE_SUBJECT_INCARNATION] != frame[FR_INCARNATION] ||
        header[H_CHOICE_ANSWER] <= 0) {
        fail(header, ERR_STALE);
        return false;
    }
    int selected = header[H_CHOICE_ANSWER];
    if (selected == first ||
        !group_discard_member(*state.actions, selected, player, physical_only) ||
        state.actions->choice_options[selected] !=
            state.objects[selected * OBJECT_WORDS + F_INCARNATION]) {
        fail(header, ERR_STALE);
        return false;
    }
    int hand = 0;
    for (int slot = 1; slot < state.slots; ++slot) {
        hand += group_discard_member(*state.actions, slot, player, physical_only);
    }
    if (!first && amount == 2 && hand > 1) {
        frame[GROUP_CHOICE_FIRST_SLOT] = selected;
        frame[GROUP_CHOICE_FIRST_INCARNATION] =
            state.objects[selected * OBJECT_WORDS + F_INCARNATION];
        finish_resolution_choice(header);
        return false;
    }
    int count = first ? 2 : 1;
    if (!preflight_discard_history(*state.actions, player, count)) {
        return false;
    }
    DiscardPlan plans[2];
    int slots[2] = {first ? first : selected, selected};
    int observations = 0, subscriptions = 0, facts = 0, nonlands = 0;
    for (int index = 0; index < count; ++index) {
        int slot = slots[index];
        if (!prepare_discard_at(*state.actions, slot, player, plans[index],
                header[H_PUBLIC_MOVE_INDEX] + observations)) {
            return false;
        }
        observations += plans[index].observed;
        int borrowed[OBJECT_WORDS];
        for (int word = 0; word < OBJECT_WORDS; ++word) {
            borrowed[word] = state.objects[slot * OBJECT_WORDS + word];
        }
        borrowed[F_DEFINITION] = borrowed[F_PRINTED_DEFINITION] = plans[index].definition;
        int types = current_public_card_types(borrowed, state.stats + slot * STAT_WORDS,
            {state.actions->definitions, state.actions->definition_count, state.actions->colors,
                state.actions->search_definitions, state.actions->search_definition_count});
        if (types < 0) {
            fail(header, ERR_UNKNOWN);
            return false;
        }
        nonlands += !(types & TYPE_LAND);
        subscriptions += required_subscriptions(*state.actions, slot, plans[index].definition);
        facts += required_departure_facts(*state.actions->source_info, slot);
        if (!validate_zone_movement(header, state.objects + slot * OBJECT_WORDS, Z_GRAVEYARD,
                state.actions->source_info)) {
            return false;
        }
    }
    if (count > EVENTS / 2 || subscriptions > SUBSCRIPTIONS - header[H_SUBSCRIPTION_COUNT] ||
        header[H_BOUNDARY_GROUP] == 2147483647 ||
        (state.tracing &&
            (header[H_TRACE_COUNT] < 0 || header[H_TRACE_COUNT] > TRACES - 2 * count))) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    if (!preflight_source_fact_space(*state.actions->source_info, facts)) {
        return false;
    }
    // All movement/facts are reserved before this instruction publishes its set.
    for (int index = 0; index < count; ++index) {
        if (!retain_departing_source(*state.actions->source_info, slots[index])) {
            return false;
        }
    }
    begin_turn_events(header, CONT_RESOLVE_EFFECT);
    ++header[H_BOUNDARY_GROUP];
    for (int index = 0; index < count; ++index) {
        if (!commit_discard_movement(*state.actions, plans[index], player, frame[FR_INSTANCE])) {
            return false;
        }
    }
    publish_discard_group(*state.actions, 0, player);
    frame[FR_EFFECT_DISCARD_NONLAND_COUNT] = nonlands;
    frame[GROUP_CHOICE_FIRST_SLOT] = 0;
    frame[GROUP_CHOICE_FIRST_INCARNATION] = 0;
    finish_resolution_choice(header);
    header[H_MODE] = M_MATCH;
    return true;
}

__device__ bool effect_choose_target_hand_discard(const EffectState &state, int selector) {
    return effect_choose_target_hand_card(state, selector, 0);
}
__device__ bool effect_choose_target_hand_exile(const EffectState &state, int linked_ability) {
    return effect_choose_target_hand_card(state, REVEALED_HAND_SELECTOR_NONLAND, linked_ability);
}

__device__ bool effect_discard_controller_group(const EffectState &state, int amount) {
    return effect_discard_player_group(state, amount, effect_frame(state)[FR_CONTROLLER], false);
}

__device__ bool effect_discard_opponent_group(const EffectState &state, int amount) {
    return effect_discard_player_group(state, amount, 1 - effect_frame(state)[FR_CONTROLLER], true);
}

__device__ bool effect_discard_nonland_count_predicate(
    const EffectState &state, int count, int unequal) {
    if (count < 0 || unequal < 0 || unequal > 1) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    state.header[H_VALUE] =
        (effect_frame(state)[FR_EFFECT_DISCARD_NONLAND_COUNT] == count) != bool(unequal);
    return true;
}

// CR701.9/608.2c: sample a uniform subset without replacement, then publish one
// simultaneous discard. The resolving envelope exclusively owns choice_options:
// +incarnation is remaining support, -incarnation is a retained sampled member.
// No object/frame layout is borrowed or extended. No identity is learned here.
__device__ bool effect_random_discard_target_chosen_x(const EffectState &state) {
    int *header = state.header;
    const int *frame = effect_frame(state);
    int player = target_player(frame[FR_TARGET]);
    int amount = frame[FR_CHOSEN_X], hand = 0;
    if (player < 0 || amount < 0) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    for (int slot = 1; slot < state.slots; ++slot) {
        hand += hand_card(*state.actions, slot, player);
    }
    int count = amount < hand ? amount : hand;
    // Legal zero/empty-hand resolutions reserve neither an envelope nor a group.
    if (!count && !header[H_CHOICE_KIND]) {
        return true;
    }
    if (count > EVENTS / 2 || !preflight_discard_history(*state.actions, player, count)) {
        if (header[H_MODE] != M_ERROR) {
            fail(header, ERR_CAPACITY);
        }
        return false;
    }
    if (!header[H_CHOICE_KIND]) {
        if (!begin_resolution_choice(*state.actions, CHOICE_KIND_RANDOM_DISCARD_GROUP, player,
                frame[FR_INSTANCE], frame[FR_SOURCE], frame[FR_INCARNATION])) {
            return false;
        }
        for (int slot = 1; slot < state.slots; ++slot) {
            state.actions->choice_options[slot] =
                hand_card(*state.actions, slot, player)
                    ? state.objects[slot * OBJECT_WORDS + F_INCARNATION]
                    : 0;
        }
    }
    if (header[H_CHOICE_KIND] != CHOICE_KIND_RANDOM_DISCARD_GROUP ||
        header[H_CHOICE_PLAYER] != player || header[H_CHOICE_FRAME] != frame[FR_INSTANCE] ||
        header[H_CHOICE_SUBJECT] != frame[FR_SOURCE] ||
        header[H_CHOICE_SUBJECT_INCARNATION] != frame[FR_INCARNATION]) {
        fail(header, ERR_STALE);
        return false;
    }
    int selected = 0;
    for (int slot = 1; slot < state.slots; ++slot) {
        int support = state.actions->choice_options[slot];
        int member = hand_card(*state.actions, slot, player)
                         ? state.objects[slot * OBJECT_WORDS + F_INCARNATION]
                         : 0;
        if (support == (-2147483647 - 1) || (support < 0 ? -support : support) != member ||
            (member && member <= 0)) {
            fail(header, ERR_STALE);
            return false;
        }
        selected += support < 0;
    }
    if (selected > count) {
        fail(header, ERR_STALE);
        return false;
    }
    if (header[H_CHANCE_RECORDING]) {
        if (header[H_CHOICE_ANSWER] > 0) {
            int slot = header[H_CHOICE_ANSWER];
            if (slot >= state.slots || state.actions->choice_options[slot] <= 0 ||
                selected >= count) {
                fail(header, ERR_STALE);
                return false;
            }
            state.actions->choice_options[slot] *= -1;
            ++selected;
            header[H_CHOICE_ANSWER] = -1;
            if (selected < count) {
                finish_resolution_choice(header);
                if (!begin_resolution_choice(*state.actions, CHOICE_KIND_RANDOM_DISCARD_GROUP,
                        player, frame[FR_INSTANCE], frame[FR_SOURCE], frame[FR_INCARNATION])) {
                    return false;
                }
            }
        }
        if (selected < count) {
            header[H_MODE] = M_CHANCE_OBSERVATION;
            return false;
        }
    } else if (!selected) {
        // Sampling is one completed operation. Retain its subset and generator
        // position across later identity/capacity waits; never reroll the set.
        unsigned int random = (unsigned int)header[H_SHUFFLE_RNG];
        int sampled[EVENTS / 2];
        for (int index = 0; index < count; ++index) {
            int rank = 0;
            if (!shuffle_below(random, hand - index, rank)) {
                fail(header, ERR_CAPACITY);
                return false;
            }
            int slot = 0;
            for (int candidate = 1; candidate < state.slots; ++candidate) {
                bool prior = false;
                for (int previous = 0; previous < index; ++previous) {
                    prior |= sampled[previous] == candidate;
                }
                if (state.actions->choice_options[candidate] > 0 && !prior && rank-- == 0) {
                    slot = candidate;
                    break;
                }
            }
            if (!slot) {
                fail(header, ERR_PROGRAM);
                return false;
            }
            sampled[index] = slot;
        }
        for (int index = 0; index < count; ++index) {
            state.actions->choice_options[sampled[index]] *= -1;
        }
        header[H_SHUFFLE_RNG] = (int)random;
        selected = count;
    }
    if (selected != count) {
        fail(header, ERR_STALE);
        return false;
    }
    DiscardPlan plans[EVENTS / 2];
    int index = 0, observations = 0, subscriptions = 0, facts = 0;
    for (int slot = 1; slot < state.slots; ++slot) {
        if (state.actions->choice_options[slot] >= 0) {
            continue;
        }
        if (!prepare_discard_at(*state.actions, slot, player, plans[index],
                header[H_PUBLIC_MOVE_INDEX] + observations) ||
            !validate_zone_movement(header, state.objects + slot * OBJECT_WORDS, Z_GRAVEYARD,
                state.actions->source_info)) {
            return false;
        }
        observations += plans[index].observed;
        subscriptions += required_subscriptions(*state.actions, slot, plans[index].definition);
        facts += required_departure_facts(*state.actions->source_info, slot);
        ++index;
    }
    if (subscriptions > SUBSCRIPTIONS - header[H_SUBSCRIPTION_COUNT] ||
        header[H_BOUNDARY_GROUP] == 2147483647 ||
        (state.tracing &&
            (header[H_TRACE_COUNT] < 0 || header[H_TRACE_COUNT] > TRACES - 2 * count))) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    if (!preflight_source_fact_space(*state.actions->source_info, facts)) {
        return false;
    }
    for (int member = 0; member < count; ++member) {
        if (!retain_departing_source(*state.actions->source_info, plans[member].slot)) {
            return false;
        }
    }
    begin_turn_events(header, CONT_RESOLVE_EFFECT);
    ++header[H_BOUNDARY_GROUP];
    for (int member = 0; member < count; ++member) {
        if (!commit_discard_movement(*state.actions, plans[member], player, frame[FR_INSTANCE])) {
            return false;
        }
    }
    publish_discard_group(*state.actions, 0, player);
    finish_resolution_choice(header);
    for (int slot = 0; slot < state.slots; ++slot) {
        state.actions->choice_options[slot] = 0;
    }
    header[H_MODE] = M_MATCH;
    return true;
}
