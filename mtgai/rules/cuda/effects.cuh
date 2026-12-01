// Private current-color import: declaration in announcement.cuh is extracted
// into its own development object and cannot supply main's effect consumers.
__device__ int current_public_colors(
    const int *object, const PublicCardTypesView &definitions, const int *stats);

// Shared effect operations; the borrowed state view is in execution_api.cuh.
// This condition consumer remains in the main control object in split mode.
// Keep its import local to the maintained consumer, outside the common ABI.
__device__ int graveyard_card_mana_value(
    const int *object, const int *stats, const PublicCardTypesView &definitions);

__device__ int event_condition_matches(const SourceInfoState &state, int kind, int minimum,
    int source, int incarnation, int controller, int event_subject, int event_incarnation);

__device__ bool effect_enter_permanent(const EffectState &state) {
    const ActionState &actions = *state.actions;
    int *frame = state.stack + (state.header[H_STACK_COUNT] - 1) * FRAME_WORDS;
    int slot = frame[FR_SOURCE];
    if (!source_in_zone(state.objects, slot, frame[FR_INCARNATION], state.slots, Z_STACK)) {
        fail(state.header, ERR_STALE);
        return false;
    }
    EntryReservations reservations = {};
    PreparedPermanentEntry entry;
    EntryAttachment attachment = {frame[FR_TARGET], frame[FR_TARGET_INCARNATION]};
    const int *printed =
        card_definition(actions, state.objects[slot * OBJECT_WORDS + F_DEFINITION]);
    if (!prepare_ordinary_entry(actions, slot, frame[FR_CONTROLLER], reservations, entry,
            printed && printed[CARD_ENCHANT_FILTER] ? &attachment : nullptr,
            printed && printed[CARD_ENTERS_PLUS_COUNTERS] == -1 ? frame[FR_CHOSEN_X] : 0)) {
        return false;
    }
    const int *definition = entry.definition;
    if (entry.omitted) {
        return true;
    }
    if (definition[CARD_ENCHANT_FILTER] && !entry.donor &&
        (!live_source(state.objects, frame[FR_TARGET], frame[FR_TARGET_INCARNATION], state.slots) ||
            aura_entry_host(actions, slot, frame[FR_TARGET]) != 1)) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    if (!validate_entry_reservations(actions, reservations)) {
        return false;
    }
    begin_turn_events(state.header, CONT_RESOLVE_EFFECT);
    bool copied_spell = state.objects[slot * OBJECT_WORDS + F_SPELL_COPY] == COPY_KIND_SPELL ||
                        state.objects[slot * OBJECT_WORDS + F_SPELL_COPY] == COPY_KIND_CARD;
    int entry_event = state.header[H_EVENT_COUNT];
    commit_ordinary_entry(actions, entry, frame[FR_EVENT_GROUP], frame[FR_INSTANCE]);
    state.events[entry_event * EVENT_WORDS + ZONE_EVENT_X] = frame[FR_CHOSEN_X];
    if (copied_spell) {
        state.objects[slot * OBJECT_WORDS + F_TOKEN] = 1;
        state.objects[slot * OBJECT_WORDS + F_SPELL_COPY] = COPY_KIND_NONE;
        state.events[entry_event * EVENT_WORDS + ZONE_EVENT_TOKEN] = 2;
    }
    return state.header[H_MODE] != M_ERROR;
}

__device__ bool effect_may(const EffectState &state) {
    int *header = state.header;
    const int *frame = effect_frame(state);
    if (!header[H_CHOICE_KIND]) {
        begin_resolution_choice(*state.actions, CHOICE_KIND_MAY, frame[FR_CONTROLLER],
            frame[FR_INSTANCE], frame[FR_SOURCE], frame[FR_INCARNATION]);
        return false;
    }
    if (header[H_CHOICE_KIND] != CHOICE_KIND_MAY || header[H_CHOICE_FRAME] != frame[FR_INSTANCE] ||
        header[H_CHOICE_ANSWER] < 0 || header[H_CHOICE_ANSWER] > 1) {
        fail(header, ERR_STALE);
        return false;
    }
    header[H_VALUE] = header[H_CHOICE_ANSWER];
    finish_resolution_choice(header);
    return true;
}

__device__ int *effect_frame(const EffectState &state) {
    return state.stack + (state.header[H_STACK_COUNT] - 1) * FRAME_WORDS;
}

// Reserve every copy and movement before committing this operation. Earlier
// instructions are not rolled back if this operation cannot reserve its rows.
__device__ bool effect_exile_copy_target_set(const EffectState &state) {
    int *header = state.header;
    int *frame = effect_frame(state);
    const ActionState &actions = *state.actions;
    if (header[H_CARD_COPY_FRAME]) {
        fail(header, ERR_STALE);
        return false;
    }
    int reserved[8] = {};
    const int *definitions[8] = {};
    int count = 0, subscriptions = 0, next_slot = 1;
    for (int group = 0; group < 8; ++group) {
        int source = frame[FR_TARGET_SET_0_SLOT + group * 2];
        if (source <= 0) {
            continue;
        }
        if (!source_in_zone(state.objects, source, frame[FR_TARGET_SET_0_INCARNATION + group * 2],
                state.slots, Z_GRAVEYARD)) {
            fail(header, ERR_STALE);
            return false;
        }
        definitions[group] =
            card_definition(actions, state.objects[source * OBJECT_WORDS + F_DEFINITION]);
        if (!definitions[group]) {
            fail(header, ERR_UNSUPPORTED);
            return false;
        }
        if (!validate_zone_movement(
                header, state.objects + source * OBJECT_WORDS, Z_EXILE, actions.source_info)) {
            return false;
        }
        while (next_slot < state.slots && !vacant_object_slot(actions, next_slot)) {
            ++next_slot;
        }
        if (next_slot == state.slots) {
            fail(header, ERR_CAPACITY);
            return false;
        }
        reserved[group] = next_slot++;
        subscriptions +=
            required_subscriptions(actions, reserved[group], definitions[group][CARD_DEFINITION]);
        ++count;
    }
    if (count > EVENTS - header[H_EVENT_COUNT] ||
        subscriptions > SUBSCRIPTIONS - header[H_SUBSCRIPTION_COUNT]) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    if (!count) {
        return true;
    }
    header[H_CARD_COPY_FRAME] = frame[FR_INSTANCE];
    header[H_CARD_COPY_BUDGET] = 0;
    begin_turn_events(header, CONT_RESOLVE_EFFECT);
    for (int group = 0; group < 8; ++group) {
        if (!reserved[group]) {
            continue;
        }
        int source = frame[FR_TARGET_SET_0_SLOT + group * 2];
        move_object(header, state.objects, state.events, source, Z_EXILE, header[H_BOUNDARY_GROUP],
            state.logs, state.tracing, actions.source_info);
        if (header[H_MODE] == M_ERROR) {
            return false;
        }
        int *event = state.events + (header[H_EVENT_COUNT] - 1) * EVENT_WORDS;
        event[E_TURN_STEP] = header[H_TURN_STEP];
        event[E_TURN] = header[H_TURN];
        bind_source_abilities(actions, source);
    }
    for (int group = 0; group < 8; ++group) {
        if (reserved[group]) {
            commit_reserved_card_copy(
                actions, reserved[group], definitions[group], frame[FR_CONTROLLER]);
            header[H_CARD_COPY_0_SLOT + group * 2] = reserved[group];
            header[H_CARD_COPY_0_INCARNATION + group * 2] =
                state.objects[reserved[group] * OBJECT_WORDS + F_INCARNATION];
        }
    }
    header[H_MODE] = M_MATCH;
    return true;
}

// CR 608.2g / 707.12: casting order is chosen during this one resolution.
// Accepted spells accumulate below the parent; neither priority nor SBAs run.
__device__ bool effect_cast_card_copies_budget(const EffectState &state, int budget) {
    int *header = state.header;
    int *frame = effect_frame(state);
    if (budget < 0 || budget == 2147483647) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    if (!header[H_CARD_COPY_FRAME]) {
        return true;
    }
    if (header[H_CARD_COPY_FRAME] != frame[FR_INSTANCE]) {
        fail(header, ERR_STALE);
        return false;
    }
    if (!header[H_CARD_COPY_BUDGET]) {
        header[H_CARD_COPY_BUDGET] = budget + 1;
    }
    if (header[H_CHOICE_KIND]) {
        if (header[H_CHOICE_KIND] != CHOICE_KIND_RESOLUTION_COPY_CAST ||
            header[H_CHOICE_FRAME] != frame[FR_INSTANCE] ||
            header[H_CHOICE_PLAYER] != frame[FR_CONTROLLER]) {
            fail(header, ERR_STALE);
            return false;
        }
        int answer = header[H_CHOICE_ANSWER];
        if (answer < 0) {
            header[H_MODE] = M_OBJECT_CHOICE;
            return false;
        }
        finish_resolution_choice(header);
        if (!answer) {
            return true;
        }
    }
    for (int copy = 0; copy < 8; ++copy) {
        int slot = header[H_CARD_COPY_0_SLOT + copy * 2];
        if (!slot) {
            continue;
        }
        if (!source_in_zone(state.objects, slot, header[H_CARD_COPY_0_INCARNATION + copy * 2],
                state.slots, Z_EXILE)) {
            fail(header, ERR_STALE);
            return false;
        }
        const int *definition =
            card_definition(*state.actions, state.objects[slot * OBJECT_WORDS + F_DEFINITION]);
        if (!definition || definition[CARD_MANA_VALUE] < 0) {
            fail(header, ERR_UNKNOWN);
            return false;
        }
        if (definition[CARD_KIND] != CARD_KIND_LAND &&
            definition[CARD_MANA_VALUE] < header[H_CARD_COPY_BUDGET]) {
            begin_resolution_choice(*state.actions, CHOICE_KIND_RESOLUTION_COPY_CAST,
                frame[FR_CONTROLLER], frame[FR_INSTANCE]);
            return false;
        }
    }
    return true;
}

__device__ void clear_card_copy_session(int *header, int instance) {
    if (instance > 0 && header[H_CARD_COPY_FRAME] == instance) {
        for (int word = H_CARD_COPY_FRAME; word <= H_CARD_COPY_7_INCARNATION; ++word) {
            header[word] = 0;
        }
    }
}

__device__ void effect_end(const EffectState &state) {
    int *item = effect_frame(state);
    clear_card_copy_session(state.header, item[FR_INSTANCE]);
    clear_entry_transaction_scratch(*state.actions, 0);
    bool spell = item[FR_SPELL] && source_in_zone(state.objects, item[FR_SOURCE],
                                       item[FR_INCARNATION], state.slots, Z_STACK);
    if (spell) {
        preserve_departing_spell(
            *state.actions->source_info, state.actions->spell_copy_snapshots, item);
        begin_turn_events(state.header, CONT_PLACE_TRIGGERS);
        move_object(state.header, state.objects, state.events, item[FR_SOURCE], Z_GRAVEYARD,
            state.header[H_BOUNDARY_GROUP], state.logs, state.tracing, state.actions->source_info);
        state.events[E_TURN_STEP] = state.header[H_TURN_STEP];
        state.events[E_TURN] = state.header[H_TURN];
    }
    // Resolution-local creation receipts never survive the owning frame.
    for (int index = 0; index < EFFECTS; ++index) {
        int *receipt = state.effects + index * EFFECT_WORDS;
        if (receipt[FX_ACTIVE] &&
            (receipt[FX_KIND] == FX_KIND_CREATED_TOKEN_COHORT ||
                receipt[FX_KIND] == FX_KIND_MOVED_CARD ||
                receipt[FX_KIND] == FX_KIND_PENDING_ATTACK_RECIPIENT ||
                receipt[FX_KIND] == FX_KIND_OUTSIDE_REVEALED_PAIR) &&
            receipt[FX_POWER] == item[FR_INSTANCE]) {
            receipt[FX_ACTIVE] = 0;
        }
    }
    item[FR_DAMAGE_RESULT_READY] = 0;
    item[FR_DAMAGE_RESULT_ACTUAL] = 0;
    item[FR_DAMAGE_RESULT_EXCESS] = 0;
    item[FR_VALID] = 0;
    --state.header[H_STACK_COUNT];
    state.header[H_MODE] = spell ? M_MATCH : M_STABILIZE;
}

// Check targets and intervening-if conditions once at resolution entry. A
// continuation after event matching must not recheck a departed source's state.
__device__ bool effect_begin(const EffectState &state, int program_count) {
    int *header = state.header;
    if (header[H_PC] < 0 || header[H_PC] >= program_count || !header[H_STACK_COUNT]) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    int *item = effect_frame(state);
    if (header[H_PC] != item[FR_PROGRAM]) {
        return true;
    }
    int source = item[FR_SOURCE], incarnation = item[FR_INCARNATION];
    if ((no_target_selected(item) && !optional_target(item[FR_TARGET_FILTER])) ||
        (item[FR_SECONDARY_TARGET_FILTER] && item[FR_SECONDARY_TARGET] == TARGET_SELECTION_NONE &&
            !optional_target(item[FR_SECONDARY_TARGET_FILTER]))) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    int result = event_condition_matches(*state.actions->source_info, item[FR_CONDITION],
        item[FR_CONDITION_MIN], source, incarnation, item[FR_CONTROLLER], item[FR_EVENT_SUBJECT],
        item[FR_EVENT_SUBJECT_INCARNATION]);
    if (result < 0) {
        fail(header, result == -1 ? ERR_UNKNOWN : ERR_PROGRAM);
        return false;
    }
    if (!result) {
        trace(header, state.logs, T_CONDITION_FAILED, source, incarnation, item[FR_INSTANCE],
            item[FR_CONDITION], header[H_CREATURE_DEATHS], item[FR_EVENT_GROUP], state.tracing);
        item[FR_VALID] = 0;
        --header[H_STACK_COUNT];
        if (header[H_MODE] != M_ERROR) {
            header[H_MODE] = M_STABILIZE;
        }
        return false;
    }
    int selected = 0, legal = 0;
    if (item[FR_TARGET_SET_TYPES]) {
        if (target_set_pending(item)) {
            fail(header, ERR_PROGRAM);
            return false;
        }
        for (int group = 0; group < 8; ++group) {
            int slot = item[FR_TARGET_SET_0_SLOT + group * 2];
            if (slot <= 0) {
                continue;
            }
            ++selected;
            int result = 0;
            if (target_lifetime_matches(state.objects, slot,
                    item[FR_TARGET_SET_0_INCARNATION + group * 2], state.slots)) {
                result = legal_card_type_target(item, group, state.objects, slot, state.slots,
                    state.stats,
                    {state.actions->definitions, state.actions->definition_count,
                        state.actions->colors},
                    false);
            }
            if (result < 0) {
                fail(header, ERR_UNKNOWN);
                return false;
            }
            if (result) {
                ++legal;
            } else {
                item[FR_TARGET_SET_0_SLOT + group * 2] = TARGET_SELECTION_NONE;
            }
        }
    }
    for (int role = 0; role < TARGET_ROLES; ++role) {
        int view[FRAME_WORDS];
        target_role_frame(item, role, view);
        if (!view[FR_TARGET_FILTER] || no_target_selected(view)) {
            continue;
        }
        ++selected;
        int target = view[FR_TARGET];
        int result = 0;
        if (target_lifetime_matches(
                state.objects, target, view[FR_TARGET_INCARNATION], state.slots)) {
            result = legal_target(view, state.objects, target, state.slots, state.stats,
                {state.actions->definitions, state.actions->definition_count,
                    state.actions->colors},
                {header, state.stack, state.actions->combat, state.actions->turn_objects});
        }
        if (result < 0) {
            fail(header, result == -1 ? ERR_UNKNOWN : ERR_PROGRAM);
            return false;
        }
        if (result) {
            ++legal;
        } else {
            trace(header, state.logs, T_INVALID_TARGET, source, incarnation, item[FR_INSTANCE],
                target, role, item[FR_EVENT_GROUP], state.tracing);
            // CR 608.2b: a legal remaining role keeps the ability resolving;
            // an illegal role cannot supply a fighter or receive an effect.
            item[target_role_word(item, role, FR_TARGET)] = TARGET_SELECTION_NONE;
        }
    }
    if (selected && !legal) {
        effect_end(state);
        return false;
    }
    return true;
}

__device__ bool effect_move_source(
    const EffectState &state, int from, int to, int finality_counters) {
    int *header = state.header;
    if (from != Z_GRAVEYARD || (to != Z_BATTLEFIELD && to != Z_HAND) || finality_counters < 0 ||
        (finality_counters && to != Z_BATTLEFIELD)) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    int *item = effect_frame(state);
    int source = item[FR_SOURCE], incarnation = item[FR_INCARNATION];
    if (source_in_zone(state.objects, source, incarnation, state.slots, from)) {
        if ((to == Z_BATTLEFIELD && state.objects[source * OBJECT_WORDS + F_CREATURE] < 0) ||
            state.objects[source * OBJECT_WORDS + F_TOKEN] != 0 ||
            state.objects[source * OBJECT_WORDS + F_SPELL_COPY] != 0 ||
            state.objects[source * OBJECT_WORDS + F_OWNER] < 0) {
            fail(header, ERR_UNKNOWN);
            return false;
        }
        if (to == Z_BATTLEFIELD) {
            int controller = state.objects[source * OBJECT_WORDS + F_OWNER];
            EntryReservations reservations = {};
            PreparedPermanentEntry entry;
            if (!prepare_ordinary_entry(*state.actions, source, controller, reservations, entry)) {
                return false;
            }
            if (!validate_entry_reservations(*state.actions, reservations)) {
                return false;
            }
            begin_turn_events(state.header, CONT_RESOLVE_EFFECT);
            commit_ordinary_entry(
                *state.actions, entry, item[FR_EVENT_GROUP], item[FR_INSTANCE], finality_counters);
        } else {
            begin_turn_events(header, CONT_RESOLVE_EFFECT);
            move_object(header, state.objects, state.events, source, to, item[FR_EVENT_GROUP],
                state.logs, state.tracing, state.actions->source_info);
            if (header[H_MODE] != M_ERROR) {
                header[H_MODE] = M_MATCH;
            }
        }
    }
    return header[H_MODE] != M_ERROR;
}

// CR 400.7d / 603.6c: follow the event's departing subject only into its
// first graveyard lifetime. The Aura owns this frame; the card's owner receives
// the permanent. A token or a later lifetime cannot be returned by this frame.
__device__ bool effect_return_event_subject(const EffectState &state) {
    const int *frame = effect_frame(state);
    int slot = frame[FR_EVENT_SUBJECT];
    long long incarnation = (long long)frame[FR_EVENT_SUBJECT_INCARNATION] + 1;
    if (incarnation > 2147483647 ||
        !source_in_zone(state.objects, slot, int(incarnation), state.slots, Z_GRAVEYARD)) {
        return true;
    }
    const int *object = state.objects + slot * OBJECT_WORDS;
    if (object[F_TOKEN] == 1) {
        return true;
    }
    if (object[F_TOKEN] != 0 || object[F_OWNER] < 0 || object[F_OWNER] >= PLAYER_COUNT) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    EntryReservations reservations = {};
    PreparedPermanentEntry entry;
    if (!prepare_ordinary_entry(*state.actions, slot, object[F_OWNER], reservations, entry) ||
        !validate_entry_reservations(*state.actions, reservations)) {
        return false;
    }
    entry.tapped = 1;
    begin_turn_events(state.header, CONT_RESOLVE_EFFECT);
    commit_ordinary_entry(*state.actions, entry, frame[FR_EVENT_GROUP], frame[FR_INSTANCE]);
    return state.header[H_MODE] != M_ERROR;
}

// CR 701.21a: sacrifice is a controller action, distinct from destruction.
// The original resolving source must still be that player's permanent.
__device__ bool effect_sacrifice_source(const EffectState &state) {
    int *header = state.header;
    const int *frame = effect_frame(state);
    int slot = frame[FR_SOURCE], incarnation = frame[FR_INCARNATION];
    if (!source_in_zone(state.objects, slot, incarnation, state.slots, Z_BATTLEFIELD)) {
        return true;
    }
    const int *object = state.objects + slot * OBJECT_WORDS;
    int controller = object[F_CONTROLLER];
    if (controller < 0 || controller >= PLAYER_COUNT) {
        fail(header, ERR_UNKNOWN);
        return false;
    }
    if (controller != frame[FR_CONTROLLER]) {
        return true;
    }
    if (object[F_OWNER] < 0 || object[F_OWNER] >= PLAYER_COUNT || object[F_TOKEN] < 0 ||
        object[F_CREATURE] < 0) {
        fail(header, ERR_UNKNOWN);
        return false;
    }
    if (incarnation == 2147483647 || EVENTS < 2) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    if (!validate_zone_movement(header, object, Z_GRAVEYARD, state.actions->source_info) ||
        !preflight_source_fact_space(*state.actions->source_info,
            required_departure_facts(*state.actions->source_info, slot))) {
        return false;
    }
    begin_turn_events(header, CONT_RESOLVE_EFFECT);
    commit_sacrifice(header, state.objects, state.events, slot, controller, frame[FR_ABILITY],
        frame[FR_INSTANCE], state.logs, state.tracing, state.actions->source_info);
    if (header[H_MODE] != M_ERROR) {
        header[H_MODE] = M_MATCH;
    }
    return header[H_MODE] != M_ERROR;
}

// CR 118.12: this choice is made by the resolving controller. A replacement
// destination still pays the chosen sacrifice. The caller queues any reflexive.
// A mandatory opponent clause is untargeted and has no decline option.
__device__ bool effect_may_sacrifice_controlled_type(
    const EffectState &state, int types, int mandatory_opponent) {
    int *header = state.header;
    const int *frame = effect_frame(state);
    // Mode 2 uses the selected player and current maximum across the type union.
    bool greatest = mandatory_opponent == 2;
    if ((types != TYPE_LAND && types != TYPE_CREATURE && types != TYPE_PLANESWALKER &&
            types != (TYPE_CREATURE | TYPE_PLANESWALKER)) ||
        (mandatory_opponent < 0 || mandatory_opponent > 2) ||
        (mandatory_opponent && types != (TYPE_CREATURE | TYPE_PLANESWALKER))) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    int player = greatest             ? target_player(frame[FR_TARGET])
                 : mandatory_opponent ? 1 - frame[FR_CONTROLLER]
                                      : frame[FR_CONTROLLER];
    if (player < 0 || player >= PLAYER_COUNT) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    int filter = greatest             ? OBJECT_CHOICE_FILTER_GREATEST_MANA_VALUE_CONTROLLED_TYPE
                 : mandatory_opponent ? OBJECT_CHOICE_FILTER_MANDATORY_CONTROLLED_TYPE
                                      : OBJECT_CHOICE_FILTER_OPTIONAL_CONTROLLED_TYPE;
    int selected_types = mandatory_opponent == 1 ? TYPE_CREATURE : types;
    int slot = choose_resolution_object(
        *state.actions, filter, selected_types, player, frame[FR_INSTANCE]);
    if (header[H_MODE] == M_OBJECT_CHOICE || slot == -1) {
        return false;
    }
    header[H_VALUE] = 0;
    if (slot <= 0) {
        return true;
    }
    const int *obj = state.objects + slot * OBJECT_WORDS;
    if (obj[F_OWNER] < 0 || obj[F_OWNER] >= PLAYER_COUNT || obj[F_TOKEN] < 0 ||
        obj[F_CREATURE] < 0) {
        fail(header, ERR_UNKNOWN);
        return false;
    }
    if (obj[F_INCARNATION] == 2147483647 || EVENTS < 2 ||
        (state.tracing && TRACES - header[H_TRACE_COUNT] < 2)) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    if (!validate_zone_movement(header, obj, Z_GRAVEYARD, state.actions->source_info) ||
        !preflight_source_fact_space(*state.actions->source_info,
            required_departure_facts(*state.actions->source_info, slot))) {
        return false;
    }
    begin_turn_events(header, CONT_RESOLVE_EFFECT);
    commit_sacrifice(header, state.objects, state.events, slot, player, frame[FR_ABILITY],
        frame[FR_INSTANCE], state.logs, state.tracing, state.actions->source_info);
    if (header[H_MODE] != M_ERROR) {
        header[H_VALUE] = 1;
        header[H_MODE] = M_MATCH;
    }
    return header[H_MODE] != M_ERROR;
}

// Admitted target movement: battlefield/graveyard to hand or exile,
// and graveyard card to its owner's library bottom with known absolute rank.
// CR 400.3 and 400.7: move_object restores owner control and a new lifetime;
// CR 704.5d: token cessation belongs to the later SBA check, not this operation.
__device__ bool move_target_with_entry(
    const EffectState &state, int from, int to, int forced_tapped) {
    if (no_target_selected(effect_frame(state))) {
        return true;
    }
    const bool bottom = from == Z_GRAVEYARD && to == Z_LIBRARY;
    const bool entry = from == Z_GRAVEYARD && to == Z_BATTLEFIELD;
    if (!((to == Z_HAND && (from == Z_BATTLEFIELD || from == Z_GRAVEYARD)) ||
            ((from == Z_BATTLEFIELD || from == Z_GRAVEYARD) && to == Z_EXILE) || bottom || entry)) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    const int *frame = effect_frame(state);
    int slot = frame[FR_TARGET];
    if (!source_in_zone(state.objects, slot, frame[FR_TARGET_INCARNATION], state.slots, from)) {
        fail(state.header, ERR_STALE);
        return false;
    }
    const int *object = state.objects + slot * OBJECT_WORDS;
    if (object[F_OWNER] < 0 || object[F_OWNER] >= PLAYER_COUNT || object[F_TOKEN] < 0) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    if (entry) {
        if (object[F_TOKEN] != 0 || object[F_SPELL_COPY] != 0) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
        EntryReservations reservations = {};
        PreparedPermanentEntry prepared;
        if (!prepare_ordinary_entry(*state.actions, slot, object[F_OWNER], reservations, prepared,
                nullptr, 0, forced_tapped) ||
            !validate_entry_reservations(*state.actions, reservations)) {
            return false;
        }
        begin_turn_events(state.header, CONT_RESOLVE_EFFECT);
        commit_ordinary_entry(
            *state.actions, prepared, state.header[H_BOUNDARY_GROUP], frame[FR_INSTANCE]);
        return state.header[H_MODE] != M_ERROR;
    }
    LibraryView library = {};
    if (bottom) {
        if (!require_single_library_bank(state.header, object[F_OWNER])) {
            return false;
        }
        if (object[F_TOKEN] != 0 || object[F_SPELL_COPY] != COPY_KIND_NONE) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
        if (!inspect_library(state.header, state.objects, state.actions->turn_objects, state.slots,
                object[F_OWNER], library)) {
            return false;
        }
    }
    begin_turn_events(state.header, CONT_RESOLVE_EFFECT);
    move_object(state.header, state.objects, state.events, slot, to, state.header[H_BOUNDARY_GROUP],
        state.logs, state.tracing, state.actions->source_info);
    state.events[E_TURN_STEP] = state.header[H_TURN_STEP];
    state.events[E_TURN] = state.header[H_TURN];
    if (state.header[H_MODE] == M_ERROR) {
        return false;
    }
    if (bottom) {
        // Preserve every represented old position, including unknown middle order.
        state.actions->turn_objects[slot * TURN_OBJECT_WORDS + TO_LIBRARY_RANK] = library.count;
        clear_library_interval(state.actions->turn_objects + slot * TURN_OBJECT_WORDS);
    }
    state.stats[slot * STAT_WORDS + STAT_CURRENT_COLORS] = -2;
    state.header[H_MODE] = M_MATCH;
    return true;
}

// CR 400.7h: a later instruction finds the actual card moved by this effect.
// Inert EFFECT rows retain TARGET/INCARNATION and use POWER for the owning
// resolution instance. No target reference is rewritten and no Frame word is borrowed.
__device__ int *moved_card_receipt(const EffectState &state) {
    int instance = effect_frame(state)[FR_INSTANCE];
    for (int index = 0; index < EFFECTS; ++index) {
        int *row = state.effects + index * EFFECT_WORDS;
        if (row[FX_ACTIVE] && row[FX_KIND] == FX_KIND_MOVED_CARD && row[FX_POWER] == instance) {
            return row;
        }
    }
    return nullptr;
}

__device__ bool effect_exile_target_card_receipt(
    const EffectState &state, int maximum_mana_value_plus_one) {
    const int *frame = effect_frame(state);
    if (no_target_selected(frame)) {
        return true;
    }
    int slot = frame[FR_TARGET];
    if (!source_in_zone(
            state.objects, slot, frame[FR_TARGET_INCARNATION], state.slots, Z_BATTLEFIELD)) {
        fail(state.header, ERR_STALE);
        return false;
    }
    int *object = state.objects + slot * OBJECT_WORDS;
    if (object[F_OWNER] < 0 || object[F_OWNER] >= PLAYER_COUNT || object[F_TOKEN] < 0 ||
        object[F_TOKEN] > 1 || object[F_SPELL_COPY] < 0 ||
        (object[F_TOKEN] == 0 && object[F_SPELL_COPY] == COPY_KIND_NONE &&
            (object[F_PRINTED_DEFINITION] <= 0 || object[F_PRINTED_CREATURE] < 0 ||
                object[F_PRINTED_CREATURE] > 1))) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    if (maximum_mana_value_plus_one < 0) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    int *receipt = nullptr;
    bool card = object[F_TOKEN] == 0 && object[F_SPELL_COPY] == COPY_KIND_NONE;
    bool return_card = card;
    if (card && maximum_mana_value_plus_one) {
        // CR202.3/400.7: query the old permanent, before restoring its printing.
        PublicCardTypesView definitions = {state.actions->definitions,
            state.actions->definition_count, state.actions->colors,
            state.actions->search_definitions, state.actions->search_definition_count};
        int value = graveyard_card_mana_value(object, state.stats + slot * STAT_WORDS, definitions);
        if (value < 0) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
        return_card = value < maximum_mana_value_plus_one;
    }
    if (moved_card_receipt(state)) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    if (return_card) {
        for (int index = 0; index < EFFECTS; ++index) {
            if (!state.effects[index * EFFECT_WORDS + FX_ACTIVE]) {
                receipt = state.effects + index * EFFECT_WORDS;
                break;
            }
        }
    }
    if ((return_card && !receipt) || object[F_INCARNATION] >= 2147483647 ||
        (state.tracing && state.header[H_TRACE_COUNT] >= TRACES) ||
        state.header[H_BOUNDARY_GROUP] >= 2147483647) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    if (!validate_zone_movement(state.header, object, Z_EXILE, state.actions->source_info) ||
        !preflight_source_fact_space(*state.actions->source_info,
            required_departure_facts(*state.actions->source_info, slot))) {
        return false;
    }
    begin_turn_events(state.header, CONT_RESOLVE_EFFECT);
    ++state.header[H_BOUNDARY_GROUP];
    move_object(state.header, state.objects, state.events, slot, Z_EXILE,
        state.header[H_BOUNDARY_GROUP], state.logs, state.tracing, state.actions->source_info);
    if (state.header[H_MODE] == M_ERROR) {
        return false;
    }
    // The departing copy's LKI/event was captured above. The card in the new
    // zone has its original printing, independently of its old copied face.
    if (card) {
        object[F_DEFINITION] = object[F_PRINTED_DEFINITION];
        object[F_CREATURE] = object[F_PRINTED_CREATURE];
    }
    state.stats[slot * STAT_WORDS + STAT_CURRENT_COLORS] = -2;
    state.events[E_TURN_STEP] = state.header[H_TURN_STEP];
    state.events[E_TURN] = state.header[H_TURN];
    if (return_card && object[F_ZONE] == Z_EXILE &&
        object[F_INCARNATION] == frame[FR_TARGET_INCARNATION] + 1) {
        for (int word = 0; word < EFFECT_WORDS; ++word) {
            receipt[word] = 0;
        }
        receipt[FX_ACTIVE] = 1;
        receipt[FX_KIND] = FX_KIND_MOVED_CARD;
        receipt[FX_TARGET] = slot;
        receipt[FX_INCARNATION] = object[F_INCARNATION];
        receipt[FX_POWER] = frame[FR_INSTANCE];
    }
    state.header[H_MODE] = M_MATCH;
    return true;
}

__device__ bool effect_return_moved_card(
    const EffectState &state, int delayed_program, int delayed_ability) {
    bool delayed = delayed_program >= 0;
    if (delayed != (delayed_ability > 0)) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    const int *frame = effect_frame(state);
    int *receipt = moved_card_receipt(state);
    if (!receipt || !source_in_zone(state.objects, receipt[FX_TARGET], receipt[FX_INCARNATION],
                        state.slots, Z_EXILE)) {
        // Conditional return and delayed creation are separate instructions.
        // Retain the old battlefield lifetime when no return can produce one.
        if (delayed) {
            if (state.header[H_SUBSCRIPTION_COUNT] >= SUBSCRIPTIONS) {
                fail(state.header, ERR_CAPACITY);
                return false;
            }
            register_delayed_next_end(*state.actions, frame[FR_SOURCE], frame[FR_INCARNATION],
                frame[FR_CONTROLLER], frame[FR_TARGET], frame[FR_TARGET_INCARNATION],
                delayed_program, delayed_ability);
        }
        if (receipt) {
            receipt[FX_ACTIVE] = 0;
        }
        return true;
    }
    int slot = receipt[FX_TARGET];
    const int *object = state.objects + slot * OBJECT_WORDS;
    if (object[F_OWNER] < 0 || object[F_OWNER] >= PLAYER_COUNT || object[F_TOKEN] != 0 ||
        object[F_SPELL_COPY] != COPY_KIND_NONE) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    EntryReservations reservations = {};
    PreparedPermanentEntry entry;
    int controller = delayed ? frame[FR_CONTROLLER] : object[F_OWNER];
    if (!prepare_ordinary_entry(
            *state.actions, slot, controller, reservations, entry, nullptr, 0, delayed ? 1 : 0)) {
        return false;
    }
    reservations.subscriptions += delayed;
    if (!validate_entry_reservations(*state.actions, reservations)) {
        return false;
    }
    if (state.header[H_BOUNDARY_GROUP] >= 2147483647) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    begin_turn_events(state.header, CONT_RESOLVE_EFFECT);
    ++state.header[H_BOUNDARY_GROUP];
    commit_ordinary_entry(
        *state.actions, entry, state.header[H_BOUNDARY_GROUP], effect_frame(state)[FR_INSTANCE]);
    if (state.header[H_MODE] == M_ERROR) {
        return false;
    }
    if (delayed) {
        int recipient = frame[FR_TARGET];
        int recipient_incarnation = frame[FR_TARGET_INCARNATION];
        if (source_in_zone(
                state.objects, slot, entry.incarnation + 1, state.slots, Z_BATTLEFIELD)) {
            recipient = slot;
            recipient_incarnation = entry.incarnation + 1;
        }
        register_delayed_next_end(*state.actions, frame[FR_SOURCE], frame[FR_INCARNATION],
            frame[FR_CONTROLLER], recipient, recipient_incarnation, delayed_program,
            delayed_ability);
    }
    receipt[FX_ACTIVE] = 0;
    return true;
}

__device__ bool effect_return_moved_card_tapped_next_end(
    const EffectState &state, int program, int ability) {
    if (program < 0 || ability <= 0) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    return effect_return_moved_card(state, program, ability);
}

__device__ bool effect_move_target(const EffectState &state, int from, int to) {
    return move_target_with_entry(state, from, to, 0);
}

__device__ bool effect_return_target_tapped(const EffectState &state) {
    return move_target_with_entry(state, Z_GRAVEYARD, Z_BATTLEFIELD, 1);
}

// Nontargeted counters use the resolving frame's controller (CR 113.7a).
// Every recipient is selected from current types/control, never source LKI.
__device__ int controlled_planeswalker(const EffectState &state, int slot, int player) {
    const int *object = state.objects + slot * OBJECT_WORDS;
    if (object[F_ZONE] != Z_BATTLEFIELD ||
        (object[F_CONTROLLER] >= 0 && object[F_CONTROLLER] < PLAYER_COUNT &&
            object[F_CONTROLLER] != player)) {
        return 0;
    }
    const int *stats = state.stats + slot * STAT_WORDS;
    if (stats[STAT_INCARNATION] != object[F_INCARNATION] || stats[STAT_TYPES] < 0) {
        return -1;
    }
    if (!(stats[STAT_TYPES] & TYPE_PLANESWALKER)) {
        return 0;
    }
    return object[F_CONTROLLER] < 0 || object[F_CONTROLLER] >= PLAYER_COUNT ? -1 : 1;
}

__device__ bool effect_controller_planeswalker_counters(
    const EffectState &state, int field, int amount) {
    int *header = state.header;
    int player = effect_frame(state)[FR_CONTROLLER];
    if (field != F_LOYALTY || amount < 0) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    if (player < 0 || player >= PLAYER_COUNT) {
        fail(header, ERR_UNKNOWN);
        return false;
    }
    if (!amount) {
        return true;
    }
    int count = 0;
    // Complete preflight: even a later unknown candidate prevents all writes.
    for (int slot = 1; slot < state.slots; ++slot) {
        int selected = controlled_planeswalker(state, slot, player);
        const int *object = state.objects + slot * OBJECT_WORDS;
        if (selected < 0 || (selected && (object[F_LOYALTY] < 0 || object[F_CREATURE] < 0))) {
            fail(header, ERR_UNKNOWN);
            return false;
        }
        if (selected && object[F_LOYALTY] > 2147483647 - amount) {
            fail(header, ERR_CAPACITY);
            return false;
        }
        count += selected;
    }
    if (count > EVENTS || (count && header[H_BOUNDARY_GROUP] == 2147483647)) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    if (!count) {
        return true;
    }
    begin_turn_events(header, CONT_RESOLVE_EFFECT);
    ++header[H_BOUNDARY_GROUP];
    for (int slot = 1; slot < state.slots; ++slot) {
        if (!controlled_planeswalker(state, slot, player)) {
            continue;
        }
        int *object = state.objects + slot * OBJECT_WORDS;
        object[F_LOYALTY] += amount;
        publish_loyalty_change(*state.actions, slot, amount, player);
        trace(header, state.logs, T_COUNTER, slot, object[F_INCARNATION],
            effect_frame(state)[FR_INSTANCE], amount, object[F_LOYALTY], header[H_BOUNDARY_GROUP],
            state.tracing);
    }
    header[H_MODE] = M_MATCH;
    return true;
}

__device__ bool effect_counter_and_loyalty_event(
    const EffectState &state, int slot, int incarnation, int field, int amount);

__device__ bool effect_source_counter(const EffectState &state, int field, int amount, bool read) {
    if ((field != F_CHARGE_COUNTERS && field != F_COUNTERS && (read || field != F_LOYALTY)) ||
        amount < 0) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    const int *item = effect_frame(state);
    if (read) {
        return read_source_information(*state.actions->source_info, item[FR_SOURCE],
            item[FR_INCARNATION], state.slots, field, state.header[H_VALUE]);
    }
    return effect_counter_and_loyalty_event(
        state, item[FR_SOURCE], item[FR_INCARNATION], field, amount);
}

__device__ bool effect_read_look_history(const EffectState &state) {
    int *item = effect_frame(state);
    int observed =
        player_looked_this_turn(state.look_history, state.actions->look_known, item[FR_CONTROLLER]);
    if (observed < 0) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    state.header[H_VALUE] = observed;
    return true;
}

__device__ bool effect_target_known(const EffectState &state) {
    int target = effect_frame(state)[FR_TARGET];
    if (!target || !current_pt_known(state.stats + target * STAT_WORDS)) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    return true;
}

__device__ bool effect_target_recalculate(const EffectState &state) {
    return state.header[H_MODE] != M_ERROR &&
           recalculate_stats(state.header, state.objects, state.stats, state.effects, state.slots,
               state.actions->subscriptions, false,
               {state.actions->definitions, state.actions->definition_count, state.actions->colors,
                   state.actions->search_definitions, state.actions->search_definition_count});
}

__device__ bool effect_temporary_target(
    const EffectState &state, int kind, int power, int toughness, int trace_kind) {
    if (no_target_selected(effect_frame(state))) {
        return true;
    }
    if (!effect_target_known(state)) {
        return false;
    }
    const int *item = effect_frame(state);
    int target = item[FR_TARGET];
    if (!write_until_end_effect(state.header, state.effects, target, item[FR_TARGET_INCARNATION],
            kind, power, toughness, 0)) {
        return false;
    }
    trace(state.header, state.logs, trace_kind, target, item[FR_TARGET_INCARNATION],
        item[FR_INSTANCE], power, toughness, item[FR_EVENT_GROUP], state.tracing);
    return effect_target_recalculate(state);
}

__device__ bool effect_modify_target(const EffectState &state, int power, int toughness) {
    return effect_temporary_target(state, FX_KIND_ADDITIVE, power, toughness, T_MODIFIER);
}

// Untargeted source changes follow the physical battlefield lifetime, even if
// its controller changes. A departed source cannot affect a later entry.
__device__ bool effect_modify_source(const EffectState &state, int power, int toughness) {
    const int *item = effect_frame(state);
    int source = item[FR_SOURCE], incarnation = item[FR_INCARNATION];
    if (!live_source(state.objects, source, incarnation, state.slots)) {
        return true;
    }
    const int *stats = state.stats + source * STAT_WORDS;
    if (!current_pt_known(stats) || stats[STAT_INCARNATION] != incarnation) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    if (!write_until_end_effect(state.header, state.effects, source, incarnation, FX_KIND_ADDITIVE,
            power, toughness, 0)) {
        return false;
    }
    trace(state.header, state.logs, T_MODIFIER, source, incarnation, item[FR_INSTANCE], power,
        toughness, item[FR_EVENT_GROUP], state.tracing);
    return effect_target_recalculate(state);
}

// Membership uses only the facts relevant to this set. Known exclusion wins
// over unrelated hidden facts; an unresolved possible member is not count zero.
__device__ int controller_creature_membership(const int *object, int controller) {
    if ((object[F_ZONE] >= 0 && object[F_ZONE] != Z_BATTLEFIELD) || object[F_CREATURE] == 0 ||
        (object[F_CONTROLLER] >= 0 && object[F_CONTROLLER] < PLAYER_COUNT &&
            object[F_CONTROLLER] != controller)) {
        return 0;
    }
    if (object[F_ZONE] < 0 || object[F_CREATURE] != 1 || object[F_CONTROLLER] < 0 ||
        object[F_CONTROLLER] >= PLAYER_COUNT) {
        return -1;
    }
    return 1;
}

// CR 608.2h: count the current set when this instruction resolves. The effect's
// controller comes from the stack frame, not a possibly departed source.
__device__ bool effect_count_controller_creatures(const EffectState &state) {
    int controller = effect_frame(state)[FR_CONTROLLER];
    if (controller < 0 || controller >= PLAYER_COUNT) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    int count = 0;
    for (int slot = 1; slot < state.slots; ++slot) {
        int member =
            controller_creature_membership(state.objects + slot * OBJECT_WORDS, controller);
        if (member < 0) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
        count += member;
    }
    // Publish only after the entire query succeeds; waits/errors cannot expose
    // a partially counted value to the following Empower instruction.
    state.header[H_VALUE] = count;
    return true;
}

// Current type/lifetime query; an unfiltered sweep does not need controller facts.
__device__ int effect_creature_membership(const EffectState &state, int slot, int controller) {
    const int *object = state.objects + slot * OBJECT_WORDS;
    if ((object[F_ZONE] >= 0 && object[F_ZONE] != Z_BATTLEFIELD) ||
        (controller >= 0 && object[F_CONTROLLER] >= 0 && object[F_CONTROLLER] != controller)) {
        return 0;
    }
    const int *stats = state.stats + slot * STAT_WORDS;
    bool current = stats[STAT_INCARNATION] == object[F_INCARNATION];
    int types = current ? stats[STAT_TYPES] : -1;
    if (types >= 0 && !(types & TYPE_CREATURE)) {
        return 0;
    }
    if (object[F_ZONE] != Z_BATTLEFIELD || types < 0 ||
        (controller >= 0 && object[F_CONTROLLER] != controller)) {
        return -1;
    }
    return 1;
}

// CR 611.2c fixes the affected set when this nontargeted effect resolves.
__device__ bool effect_creatures(
    const EffectState &state, int power, int toughness, int keywords, bool all) {
    int controller = effect_frame(state)[FR_CONTROLLER];
    if (controller < 0 || controller >= PLAYER_COUNT) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    int needed = 0, available = 0;
    for (int slot = 1; slot < state.slots; ++slot) {
        const int *object = state.objects + slot * OBJECT_WORDS;
        int member = effect_creature_membership(state, slot, all ? -1 : controller);
        if (member == 0) {
            continue;
        }
        if (member < 0) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
        if (!(keywords ? current_keywords_known(state.stats + slot * STAT_WORDS)
                       : current_pt_known(state.stats + slot * STAT_WORDS)) ||
            state.stats[slot * STAT_WORDS + STAT_INCARNATION] != object[F_INCARNATION]) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
        ++needed;
    }
    for (int index = 0; index < EFFECTS; ++index) {
        available += !state.effects[index * EFFECT_WORDS + FX_ACTIVE];
    }
    if (available < needed || state.header[H_EFFECT_TIMESTAMP] < 0 ||
        state.header[H_EFFECT_TIMESTAMP] > 2147483647 - needed) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    for (int slot = 1; slot < state.slots; ++slot) {
        const int *object = state.objects + slot * OBJECT_WORDS;
        if (effect_creature_membership(state, slot, all ? -1 : controller) == 1) {
            write_until_end_effect(state.header, state.effects, slot, object[F_INCARNATION],
                FX_KIND_ADDITIVE, power, toughness, keywords);
            trace(state.header, state.logs, keywords ? T_KEYWORDS : T_MODIFIER, slot,
                object[F_INCARNATION], effect_frame(state)[FR_INSTANCE],
                keywords ? keywords : power, keywords ? 0 : toughness,
                effect_frame(state)[FR_EVENT_GROUP], state.tracing);
        }
    }
    return effect_target_recalculate(state);
}

__device__ bool effect_controller_creatures(
    const EffectState &state, int power, int toughness, int keywords) {
    return effect_creatures(state, power, toughness, keywords, false);
}

__device__ bool effect_modify_all_creatures(const EffectState &state, int power, int toughness) {
    return effect_creatures(state, power, toughness, 0, true);
}

__device__ bool effect_modify_controller_creatures(
    const EffectState &state, int power, int toughness) {
    return effect_controller_creatures(state, power, toughness, 0);
}

__device__ bool effect_grant_controller_creatures_keywords(const EffectState &state, int keywords) {
    if (keywords <= 0 || (keywords & ~KEYWORD_MASK)) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    return effect_controller_creatures(state, 0, 0, keywords);
}

__device__ bool effect_set_base_target(const EffectState &state, int power, int toughness) {
    return effect_temporary_target(
        state, FX_KIND_BASE_POWER_TOUGHNESS, power, toughness, T_BASE_POWER_TOUGHNESS);
}

// One shared until-end-of-turn keyword grant. Targeting/subject selection is
// owned by the caller and effect_begin; the modifier stores an exact lifetime.
__device__ bool grant_keywords(
    const EffectState &state, int subject, int incarnation, int keywords) {
    if (keywords <= 0 || (keywords & ~KEYWORD_MASK)) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    int *item = effect_frame(state);
    if (!live_source(state.objects, subject, incarnation, state.slots)) {
        return true;
    }
    if (!current_keywords_known(state.stats + subject * STAT_WORDS) ||
        state.stats[subject * STAT_WORDS + STAT_INCARNATION] != incarnation) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    if (!write_until_end_effect(
            state.header, state.effects, subject, incarnation, FX_KIND_ADDITIVE, 0, 0, keywords)) {
        return false;
    }
    trace(state.header, state.logs, T_KEYWORDS, subject, incarnation, item[FR_INSTANCE], keywords,
        0, item[FR_EVENT_GROUP], state.tracing);
    return effect_target_recalculate(state);
}

// Attack-trigger subject grants remain nontargeted.
__device__ bool effect_subject_keywords(const EffectState &state, int keywords) {
    const int *frame = effect_frame(state);
    return grant_keywords(
        state, frame[FR_EVENT_SUBJECT], frame[FR_EVENT_SUBJECT_INCARNATION], keywords);
}

// Source grants are nontargeted and retain the announcing source lifetime.
__device__ bool effect_source_keywords(const EffectState &state, int keywords) {
    const int *frame = effect_frame(state);
    return grant_keywords(state, frame[FR_SOURCE], frame[FR_INCARNATION], keywords);
}

// This changes the blocking rules; it does not grant a keyword ability.
__device__ bool effect_target_cant_be_blocked(const EffectState &state) {
    const int *frame = effect_frame(state);
    if (no_target_selected(frame)) {
        return true;
    }
    if (!write_until_end_effect(state.header, state.effects, frame[FR_TARGET],
            frame[FR_TARGET_INCARNATION], FX_KIND_CANT_BE_BLOCKED, 0, 0, 0)) {
        return false;
    }
    return effect_target_recalculate(state);
}

__device__ bool effect_target_keywords(const EffectState &state, int keywords) {
    if (no_target_selected(effect_frame(state))) {
        return true;
    }
    const int *frame = effect_frame(state);
    return grant_keywords(state, frame[FR_TARGET], frame[FR_TARGET_INCARNATION], keywords);
}

__device__ bool effect_add_mana(const EffectState &state, int color, int restriction) {
    int *item = effect_frame(state);
    int controller = item[FR_CONTROLLER], value = state.header[H_VALUE];
    if (controller < 0 || controller >= PLAYER_COUNT || color < 0 || color >= MANA_TYPE_COUNT ||
        value < 0 || state.mana[controller * MANA_TYPE_COUNT + color] > 2147483647 - value) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    state.mana[controller * MANA_TYPE_COUNT + color] += value;
    if (state.actions && value) {
        int source = item[FR_SOURCE], definition = -1;
        int physical_kind = MPK_UNKNOWN, printed_definition = -1;
        if (source > 0 && source < state.slots &&
            state.objects[source * OBJECT_WORDS + F_INCARNATION] == item[FR_INCARNATION]) {
            const int *producer = state.objects + source * OBJECT_WORDS;
            definition = producer[F_DEFINITION];
            physical_kind = mana_observation_physical_kind(producer);
            printed_definition = producer[F_PRINTED_DEFINITION];
        }
        observe_mana(state.actions->mana_observer, state.header, MO_KIND_ADD, controller, source,
            item[FR_INCARNATION], definition, item[FR_ABILITY], color, restriction, value,
            MO_REASON_EFFECT, item[FR_INSTANCE], physical_kind, printed_definition);
    }
    trace(state.header, state.logs, T_MANA, item[FR_SOURCE], item[FR_INCARNATION],
        item[FR_INSTANCE], value, state.mana[controller * MANA_TYPE_COUNT + color],
        item[FR_EVENT_GROUP], state.tracing);
    return state.header[H_MODE] != M_ERROR;
}

// CR 701.4/701.5: returning a spell is movement, not a counter attempt.
__device__ bool effect_return_target_owner_hand(const EffectState &state) {
    const int *frame = effect_frame(state);
    int slot = frame[FR_TARGET];
    if (no_target_selected(frame)) {
        return true;
    }
    if (source_in_zone(
            state.objects, slot, frame[FR_TARGET_INCARNATION], state.slots, Z_BATTLEFIELD)) {
        return effect_move_target(state, Z_BATTLEFIELD, Z_HAND);
    }
    int index =
        target_spell_index(state.header, state.stack, frame, slot, frame[FR_TARGET_INCARNATION]);
    if (index < 0 ||
        !source_in_zone(state.objects, slot, frame[FR_TARGET_INCARNATION], state.slots, Z_STACK)) {
        return true;
    }
    const int *object = state.objects + slot * OBJECT_WORDS;
    if (object[F_OWNER] < 0 || object[F_OWNER] >= PLAYER_COUNT || object[F_TOKEN] < 0 ||
        object[F_SPELL_COPY] < 0) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    if (object[F_INCARNATION] == 2147483647 || state.header[H_BOUNDARY_GROUP] == 2147483647) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    const SourceInfoState &information = *state.actions->source_info;
    if (!validate_zone_movement(state.header, object, Z_HAND, &information) ||
        !preflight_source_fact_space(information, required_departure_facts(information, slot))) {
        return false;
    }
    ++state.header[H_BOUNDARY_GROUP];
    begin_turn_events(state.header, CONT_RESOLVE_EFFECT);
    preserve_departing_spell(
        information, state.actions->spell_copy_snapshots, state.stack + index * FRAME_WORDS);
    move_object(state.header, state.objects, state.events, slot, Z_HAND,
        state.header[H_BOUNDARY_GROUP], state.logs, state.tracing, &information);
    if (state.header[H_MODE] == M_ERROR) {
        return false;
    }
    state.events[E_TURN_STEP] = state.header[H_TURN_STEP];
    state.events[E_TURN] = state.header[H_TURN];
    // The resolving frame moves too; executors reacquire it through effect_frame.
    for (int row = index; row + 1 < state.header[H_STACK_COUNT]; ++row) {
        for (int word = 0; word < FRAME_WORDS; ++word) {
            state.stack[row * FRAME_WORDS + word] = state.stack[(row + 1) * FRAME_WORDS + word];
        }
    }
    state.stack[(state.header[H_STACK_COUNT] - 1) * FRAME_WORDS + FR_VALID] = 0;
    --state.header[H_STACK_COUNT];
    state.stats[slot * STAT_WORDS + STAT_CURRENT_COLORS] = -2;
    state.header[H_MODE] = state.header[H_EVENT_COUNT] ? M_MATCH : M_RESOLVE;
    return true;
}

__device__ bool effect_counter_target_spell(const EffectState &state) {
    if (no_target_selected(effect_frame(state))) {
        return true;
    }
    int *header = state.header;
    int index = related_stack_index(*state.actions);
    if (index < 0) {
        return true;
    }
    const int *frame = state.stack + index * FRAME_WORDS;
    int source = frame[FR_SOURCE], incarnation = frame[FR_INCARNATION];
    const int *object = state.objects + source * OBJECT_WORDS;
    if (!frame[FR_SPELL]) {
        if (frame[FR_ABILITY_KIND] != STACK_ABILITY_KIND_TRIGGERED &&
            frame[FR_ABILITY_KIND] != STACK_ABILITY_KIND_ACTIVATED) {
            fail(header, ERR_STALE);
            return false;
        }
        counter_stack_object(*state.actions, index);
        return true;
    }
    if (!source_in_zone(state.objects, source, incarnation, state.slots, Z_STACK)) {
        fail(header, ERR_STALE);
        return false;
    }
    if (spell_counter_prevented(*state.actions, index)) {
        return true;
    }
    if (object[F_OWNER] < 0 || object[F_OWNER] >= PLAYER_COUNT || object[F_TOKEN] < 0 ||
        object[F_SPELL_COPY] < 0) {
        fail(header, ERR_UNKNOWN);
        return false;
    }
    if (incarnation == 2147483647 || header[H_BOUNDARY_GROUP] == 2147483647) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    const SourceInfoState &information = *state.actions->source_info;
    if (!preflight_source_fact_space(information, required_departure_facts(information, source))) {
        return false;
    }
    ++header[H_BOUNDARY_GROUP];
    begin_turn_events(header, CONT_RESOLVE_EFFECT);
    counter_stack_object(*state.actions, index);
    if (header[H_MODE] == M_ERROR) {
        return false;
    }
    // Countering compacts the resolving frame too. The executor must obtain
    // its new location via effect_frame, never keep a pointer to the old top.
    header[H_MODE] = header[H_EVENT_COUNT] ? M_MATCH : M_RESOLVE;
    return header[H_MODE] != M_ERROR;
}

__device__ bool effect_counter_unless_pay_generic(
    const EffectState &state, int amount, int original_opponent) {
    if (amount < 0) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    return request_unless_payment(*state.actions, amount, original_opponent);
}

__device__ bool effect_counter_unless_pay_discard(const EffectState &state) {
    return request_unless_payment(*state.actions, -1, 1);
}

__device__ bool effect_select_target_role(const EffectState &state, int role) {
    if (role < 0 || role >= TARGET_ROLES) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    int *frame = effect_frame(state);
    select_target_role(frame, role);
    return true;
}

__device__ bool effect_copy_target_token(const EffectState &state) {
    const int *frame = effect_frame(state);
    if (no_target_selected(frame)) {
        return true;
    }
    int target = frame[FR_TARGET];
    if (!source_in_zone(
            state.objects, target, frame[FR_TARGET_INCARNATION], state.slots, Z_BATTLEFIELD)) {
        return true;
    }
    // Earlier modes may change the selected object's zone, type or controller.
    int legal = legal_target(frame, state.objects, target, state.slots, state.stats,
        {state.actions->definitions, state.actions->definition_count, state.actions->colors},
        {state.header, state.stack, state.actions->combat, state.actions->turn_objects});
    if (legal < 0) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    return !legal || create_source_token_copy(*state.actions, target, frame[FR_TARGET_INCARNATION],
                         frame[FR_CONTROLLER], frame[FR_INSTANCE], state.effects);
}

__device__ bool effect_copy_source_token(const EffectState &state) {
    const int *frame = effect_frame(state);
    return create_source_token_copy(*state.actions, frame[FR_SOURCE], frame[FR_INCARNATION],
        frame[FR_CONTROLLER], frame[FR_INSTANCE], state.effects);
}

__device__ bool effect_copy_target_player_creatures(
    const EffectState &state, int keywords, int program) {
    const int *frame = effect_frame(state);
    return create_token_copies(*state.actions, target_player(frame[FR_TARGET]),
        frame[FR_CONTROLLER], keywords, program, frame[FR_INSTANCE], state.effects);
}

__device__ bool effect_create_tokens(const EffectState &state, int definition, int count) {
    const int *frame = effect_frame(state);
    return create_tokens(
        *state.actions, definition, count, frame[FR_CONTROLLER], frame[FR_INSTANCE]);
}

// Resolution-defined X is a typed world query, never a casting choice or receipt.
__device__ bool effect_create_tokens_dynamic(
    const EffectState &state, int definition, int amount_kind) {
    int count;
    bool known;
    if (!read_effect_amount(
            state.header, amount_kind, effect_frame(state)[FR_CONTROLLER], count, known)) {
        return false;
    }
    if (!known) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    return count == 0 || effect_create_tokens(state, definition, count);
}

// In a duel every legal opposing-permanent target has this controller.
// The trigger controller is captured; source control, target ownership and
// destination reset cannot change the recipient after destruction.
__device__ bool effect_create_opponent_tokens(const EffectState &state, int definition, int count) {
    const int *frame = effect_frame(state);
    int controller = frame[FR_CONTROLLER];
    if (controller < 0 || controller >= PLAYER_COUNT) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    if (frame[FR_TARGET_FILTER] != TARGET_FILTER_OPPONENT_PERMANENT || no_target_selected(frame)) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    return create_tokens(*state.actions, definition, count, 1 - controller, frame[FR_INSTANCE]);
}

// Save the actual single creation occurrence before event matching resumes.
// The result belongs only to this resolving frame and this exact incarnation.
__device__ bool effect_create_token_result(const EffectState &state, int definition) {
    if (!effect_create_tokens(state, definition, 1)) {
        return false;
    }
    const int *frame = effect_frame(state);
    for (int index = 0; index < state.header[H_EVENT_COUNT]; ++index) {
        const int *event = state.events + index * EVENT_WORDS;
        if (event[E_KIND] == EV_TOKEN_CREATED) {
            state.header[H_CREATED_TOKEN_SLOT] = event[E_SUBJECT];
            state.header[H_CREATED_TOKEN_INCARNATION] = event[E_INCARNATION];
            state.header[H_CREATED_TOKEN_FRAME] = frame[FR_INSTANCE];
            return true;
        }
    }
    fail(state.header, ERR_PROGRAM);
    return false;
}

// Retain each actual creation occurrence across event matching and any nested
// zone-return event group. Inert rows borrow the existing effect table; POWER
// keys the owning resolution instance, TARGET/INCARNATION the produced lifetime.
// They carry no characteristic modifier, duration, or source-slot identity.
__device__ bool effect_create_token_cohort(const EffectState &state, int definition, int count) {
    const int *frame = effect_frame(state);
    int free = 0;
    for (int index = 0; index < EFFECTS; ++index) {
        const int *receipt = state.effects + index * EFFECT_WORDS;
        if (receipt[FX_ACTIVE] && receipt[FX_KIND] == FX_KIND_CREATED_TOKEN_COHORT &&
            receipt[FX_POWER] == frame[FR_INSTANCE]) {
            fail(state.header, ERR_PROGRAM);
            return false;
        }
        free += !receipt[FX_ACTIVE];
    }
    if (count <= 0 || frame[FR_INSTANCE] <= 0) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    if (free < count) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    if (!effect_create_tokens(state, definition, count)) {
        return false;
    }
    int created = 0, next = 0;
    for (int index = 0; index < state.header[H_EVENT_COUNT]; ++index) {
        const int *event = state.events + index * EVENT_WORDS;
        if (event[E_KIND] != EV_TOKEN_CREATED) {
            continue;
        }
        while (next < EFFECTS && state.effects[next * EFFECT_WORDS + FX_ACTIVE]) {
            ++next;
        }
        if (next == EFFECTS || created == count) {
            fail(state.header, ERR_PROGRAM);
            return false;
        }
        int *receipt = state.effects + next++ * EFFECT_WORDS;
        for (int field = 0; field < EFFECT_WORDS; ++field) {
            receipt[field] = 0;
        }
        receipt[FX_ACTIVE] = 1;
        receipt[FX_KIND] = FX_KIND_CREATED_TOKEN_COHORT;
        receipt[FX_TARGET] = event[E_SUBJECT];
        receipt[FX_INCARNATION] = event[E_INCARNATION];
        receipt[FX_POWER] = frame[FR_INSTANCE];
        ++created;
    }
    if (created != count) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    return true;
}

// Count cards in the controller's current private zone, independently of the
// printed definition, current controller of a card, or the source's exit tag.
// Void capacity, tokens and spell copies cannot contribute. Unknown relevant
// cardness/ownership/zone is not converted into a guessed quotient.
__device__ bool effect_created_token_zone_counters(
    const EffectState &state, int zone, int divisor) {
    const int *frame = effect_frame(state);
    int controller = frame[FR_CONTROLLER];
    if (zone != Z_GRAVEYARD || divisor <= 0 || controller < 0 || controller >= PLAYER_COUNT) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    int cards = 0, recipients = 0;
    for (int slot = 1; slot < state.slots; ++slot) {
        const int *object = state.objects + slot * OBJECT_WORDS;
        if ((object[F_ZONE] >= 0 && object[F_ZONE] != zone) || object[F_TOKEN] == 1 ||
            object[F_SPELL_COPY] > 0 ||
            (object[F_OWNER] >= 0 && object[F_OWNER] < PLAYER_COUNT &&
                object[F_OWNER] != controller)) {
            continue;
        }
        if (object[F_ZONE] != zone || object[F_TOKEN] != 0 || object[F_SPELL_COPY] != 0 ||
            object[F_OWNER] != controller) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
        ++cards;
    }
    CounterPlacementState placement = {state.header, state.objects, state.stats, state.effects,
        {state.effects, state.objects, state.actions->subscriptions,
            state.header[H_SUBSCRIPTION_COUNT], state.slots, state.stats, state.header[H_ACTIVE],
            {state.actions->definitions, state.actions->definition_count, state.actions->colors,
                state.actions->search_definitions, state.actions->search_definition_count}},
        state.logs, state.tracing};
    int amount = cards / divisor;
    for (int commit = 0; commit < 2; ++commit) {
        for (int index = 0; index < EFFECTS; ++index) {
            int *receipt = state.effects + index * EFFECT_WORDS;
            if (!receipt[FX_ACTIVE] || receipt[FX_KIND] != FX_KIND_CREATED_TOKEN_COHORT ||
                receipt[FX_POWER] != frame[FR_INSTANCE]) {
                continue;
            }
            recipients += !commit;
            if (!place_effect_counter(placement, receipt[FX_TARGET], receipt[FX_INCARNATION],
                    F_COUNTERS, amount, frame[FR_INSTANCE], frame[FR_EVENT_GROUP], commit != 0)) {
                return false;
            }
            if (commit) {
                receipt[FX_ACTIVE] = 0;
            }
        }
        if (!recipients) {
            fail(state.header, ERR_PROGRAM);
            return false;
        }
    }
    return true;
}

// Bounded creation-result contract: no target, guessed slot, or retained pointer.
__device__ bool effect_create_token_keywords_eot(
    const EffectState &state, int definition, int keywords) {
    if (keywords <= 0 || (keywords & ~KEYWORD_MASK)) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    const int *frame = effect_frame(state);
    return create_tokens(*state.actions, definition, 1, frame[FR_CONTROLLER], frame[FR_INSTANCE],
        false, state.effects, keywords);
}

__device__ bool effect_create_tapped_tokens(const EffectState &state, int definition, int count) {
    const int *frame = effect_frame(state);
    return create_tokens(
        *state.actions, definition, count, frame[FR_CONTROLLER], frame[FR_INSTANCE], true);
}

// CR 303.4m/608.2h: enchanted-object references are not new targets.
// Read the Aura's current public attachment or retained predeparture facts.
__device__ int enchanted_object(const EffectState &state) {
    const int *frame = effect_frame(state);
    int slot = 0, incarnation = 0;
    if (!read_source_information(*state.actions->source_info, frame[FR_SOURCE],
            frame[FR_INCARNATION], state.slots, F_ATTACHED, slot) ||
        !read_source_information(*state.actions->source_info, frame[FR_SOURCE],
            frame[FR_INCARNATION], state.slots, F_ATTACHED_INCARNATION, incarnation)) {
        return -1;
    }
    return live_source(state.objects, slot, incarnation, state.slots) ? slot : 0;
}

// The caller supplies a legal current reference. Capability follows the current
// copiable face; ordinary creatures are legal targets without an inset to create.
__device__ bool effect_prepare_permanent(const EffectState &state, int source, int incarnation) {
    const ActionState &actions = *state.actions;
    const int *definition =
        card_definition(actions, state.objects[source * OBJECT_WORDS + F_DEFINITION]);
    if (!definition) {
        fail(state.header, ERR_UNSUPPORTED);
        return false;
    }
    if (!definition[CARD_PREPARED_FACE]) {
        return true;
    }
    int prepared = 0;
    if (!read_source_information(*state.actions->source_info, source, incarnation, state.slots,
            SOURCE_PROPERTY_PREPARED, prepared)) {
        return false;
    }
    if (prepared) {
        return true;
    }
    if (!validate_preparation(actions, source, definition, false)) {
        return false;
    }
    begin_turn_events(state.header, CONT_RESOLVE_EFFECT);
    commit_preparation(actions, source, definition);
    if (state.header[H_MODE] != M_ERROR) {
        state.header[H_MODE] = M_MATCH;
    }
    return state.header[H_MODE] != M_ERROR;
}

// Preparing an existing permanent never grants a replacement lifetime permission.
__device__ bool effect_prepare_source(const EffectState &state, int action, int reference) {
    if (action == 1 && reference == 2) {
        int target = enchanted_object(state);
        if (target < 0) {
            return false;
        }
        if (target) {
            consume_prepared_permission(
                *state.actions, target, state.objects[target * OBJECT_WORDS + F_INCARNATION]);
        }
        return true;
    }
    if (action || reference) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    const int *frame = effect_frame(state);
    int source = frame[FR_SOURCE], incarnation = frame[FR_INCARNATION];
    if (!live_source(state.objects, source, incarnation, state.slots)) {
        return true;
    }
    return effect_prepare_permanent(state, source, incarnation);
}

__device__ bool effect_prepare_target(const EffectState &state) {
    const int *frame = effect_frame(state);
    if (no_target_selected(frame) ||
        !live_source(state.objects, frame[FR_TARGET], frame[FR_TARGET_INCARNATION], state.slots)) {
        return true;
    }
    return effect_prepare_permanent(state, frame[FR_TARGET], frame[FR_TARGET_INCARNATION]);
}

// CR 701.26b: an already untapped permanent produces no untap event. Eligibility
// during the ordinary untap step is separate from an effect instructing untap.
// The caller resolves its own reference; this service does not impose turn-step
// eligibility. CR 122.1d replaces any actual untap with one stun removal.
__device__ bool effect_untap_permanent(const EffectState &state, int target) {
    const int *frame = effect_frame(state);
    const int *object = state.objects + target * OBJECT_WORDS;
    if (object[F_TAPPED] < 0 || object[F_TAPPED] > 1 || object[F_CONTROLLER] < 0 ||
        object[F_CONTROLLER] >= PLAYER_COUNT || object[F_CREATURE] < 0) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    if (!object[F_TAPPED]) {
        return true;
    }
    if (object[F_STUN_COUNTERS] < 0) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    if (object[F_STUN_COUNTERS]) {
        int *counter = state.objects + target * OBJECT_WORDS + F_STUN_COUNTERS;
        --*counter;
        trace(state.header, state.logs, T_COUNTER, target, object[F_INCARNATION],
            frame[FR_INSTANCE], -1, *counter, frame[FR_EVENT_GROUP], state.tracing);
        return state.header[H_MODE] != M_ERROR;
    }
    begin_turn_events(state.header, CONT_RESOLVE_EFFECT);
    commit_untap(state.header, state.objects, state.events, target, state.logs, state.tracing,
        frame[FR_INSTANCE]);
    if (state.header[H_MODE] != M_ERROR) {
        state.header[H_MODE] = M_MATCH;
    }
    return state.header[H_MODE] != M_ERROR;
}

// CR 201.5 and 400.7: self-reference is the original object, never a returned
// incarnation. A missing source does not counter its independent stack ability.
__device__ bool effect_untap_source(const EffectState &state) {
    const int *frame = effect_frame(state);
    if (!source_in_zone(
            state.objects, frame[FR_SOURCE], frame[FR_INCARNATION], state.slots, Z_BATTLEFIELD)) {
        return true;
    }
    return effect_untap_permanent(state, frame[FR_SOURCE]);
}

__device__ bool effect_untap_target(const EffectState &state, int reference, int tapped) {
    if (reference == 2 && tapped == 1) {
        int target = enchanted_object(state);
        if (target < 0) {
            return false;
        }
        if (!target || state.objects[target * OBJECT_WORDS + F_TAPPED] == 1) {
            return true;
        }
        if (state.objects[target * OBJECT_WORDS + F_TAPPED] != 0) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
        begin_turn_events(state.header, CONT_RESOLVE_EFFECT);
        state.objects[target * OBJECT_WORDS + F_TAPPED] = 1;
        turn_event(state.header, state.events, EV_TAPPED, target,
            state.objects[target * OBJECT_WORDS + F_INCARNATION],
            state.objects[target * OBJECT_WORDS + F_CONTROLLER],
            state.objects[target * OBJECT_WORDS + F_CREATURE]);
        state.header[H_MODE] = M_MATCH;
        return true;
    }
    if (reference || (tapped != 0 && tapped != 1)) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    const int *frame = effect_frame(state);
    if (no_target_selected(frame)) {
        return true;
    }
    if (!source_in_zone(state.objects, frame[FR_TARGET], frame[FR_TARGET_INCARNATION], state.slots,
            Z_BATTLEFIELD)) {
        fail(state.header, ERR_STALE);
        return false;
    }
    if (tapped == 1) {
        int *target = state.objects + frame[FR_TARGET] * OBJECT_WORDS;
        if (target[F_TAPPED] == 1) {
            return true;
        }
        if (target[F_TAPPED] != 0) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
        begin_turn_events(state.header, CONT_RESOLVE_EFFECT);
        target[F_TAPPED] = 1;
        turn_event(state.header, state.events, EV_TAPPED, frame[FR_TARGET], target[F_INCARNATION],
            target[F_CONTROLLER], target[F_CREATURE]);
        state.header[H_MODE] = M_MATCH;
        return true;
    }
    return effect_untap_permanent(state, frame[FR_TARGET]);
}

// Zone-transfer occurrences name the departing lifetime; entry creates the next.
// CR 608.2h reads the same entering object now, or its latest departure facts.
__device__ bool effect_read_entry_subject_mountain(const EffectState &state) {
    const int *frame = effect_frame(state);
    int value = 0;
    if (!read_source_information(*state.actions->source_info, frame[FR_EVENT_SUBJECT],
            frame[FR_EVENT_SUBJECT_INCARNATION] + 1, state.slots,
            SOURCE_PROPERTY_ENTRY_SUBJECT_MOUNTAIN, value)) {
        return false;
    }
    state.header[H_VALUE] = value;
    return true;
}

// Resolution-scoped, nontargeted selection: only retained mill-result lifetimes.
__device__ bool effect_may_return_milled_permanent(const EffectState &state) {
    const int *frame = effect_frame(state);
    int slot =
        choose_resolution_object(*state.actions, OBJECT_CHOICE_FILTER_OPTIONAL_MILLED_PERMANENT, 0,
            frame[FR_CONTROLLER], frame[FR_INSTANCE]);
    if (state.header[H_MODE] == M_OBJECT_CHOICE || slot == -1) {
        return false;
    }
    if (slot > 0) {
        const int *obj = state.objects + slot * OBJECT_WORDS;
        if (obj[F_INCARNATION] == 2147483647) {
            fail(state.header, ERR_CAPACITY);
            return false;
        }
        if (!validate_zone_movement(state.header, obj, Z_HAND, state.actions->source_info) ||
            !preflight_source_fact_space(*state.actions->source_info,
                required_departure_facts(*state.actions->source_info, slot))) {
            return false;
        }
        begin_turn_events(state.header, CONT_RESOLVE_EFFECT);
        move_object(state.header, state.objects, state.events, slot, Z_HAND,
            state.header[H_BOUNDARY_GROUP], state.logs, state.tracing, state.actions->source_info);
        if (state.header[H_MODE] == M_ERROR) {
            return false;
        }
        state.stats[slot * STAT_WORDS + STAT_CURRENT_COLORS] = -2;
        state.header[H_MODE] = M_MATCH;
    }
    state.header[H_MILLED_FRAME] = state.header[H_MILLED_PC] = 0;
    return true;
}

__device__ bool effect_read_controller_zone_threshold(
    const EffectState &state, int zone, int minimum) {
    const ActionState &actions = *state.actions;
    if (zone != Z_GRAVEYARD || minimum <= 0) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    ContinuousRulesView view = {state.effects, state.objects, actions.subscriptions,
        state.header[H_SUBSCRIPTION_COUNT], state.slots, state.stats, state.header[H_ACTIVE]};
    int result =
        current_zone_card_threshold(view, effect_frame(state)[FR_CONTROLLER], zone, minimum);
    if (result < 0) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    state.header[H_VALUE] = result;
    return true;
}

// Narrow composable services; card identity and procedure addresses are data.
__device__ bool effect_count_controller_islands(const EffectState &state) {
    int count = 0;
    int player = effect_frame(state)[FR_CONTROLLER];
    for (int slot = 1; slot < state.slots; ++slot) {
        const int *object = state.objects + slot * OBJECT_WORDS;
        if (object[F_ZONE] != Z_BATTLEFIELD ||
            (object[F_CONTROLLER] >= 0 && object[F_CONTROLLER] != player)) {
            continue;
        }
        const int *stats = state.stats + slot * STAT_WORDS;
        if (stats[STAT_INCARNATION] != object[F_INCARNATION] || stats[STAT_TYPES] < 0) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
        if (!(stats[STAT_TYPES] & TYPE_LAND)) {
            continue;
        }
        if (stats[STAT_ISLAND] == 0) {
            continue;
        }
        if (stats[STAT_ISLAND] < 0 || object[F_CONTROLLER] < 0) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
        count += stats[STAT_ISLAND] != 0;
    }
    state.header[H_VALUE] = count;
    return true;
}

// This listener repeats until the beginning of its frozen controller's next turn.
// It never reads its former permanent's current zone, controller or abilities.
__device__ bool register_attack_listener(
    const EffectState &state, int program, int ability, int binding) {
    int *header = state.header;
    const int *frame = effect_frame(state);
    if (program < 0 || program >= state.actions->source_info->program_count || ability <= 0 ||
        frame[FR_CONTROLLER] < 0 || frame[FR_CONTROLLER] >= PLAYER_COUNT || header[H_TURN] < 0) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    int index = 0;
    for (; index < header[H_SUBSCRIPTION_COUNT]; ++index) {
        const int *row = state.actions->subscriptions + index * SUB_WORDS;
        if ((row[SUB_SOURCE_BINDING] == BIND_DELAYED_ATTACK_DEFENSE ||
                row[SUB_SOURCE_BINDING] == BIND_DELAYED_OPPONENT_ATTACK_GRANT) &&
            !row[SUB_ENABLED]) {
            break;
        }
    }
    if (index == SUBSCRIPTIONS) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    if (index == header[H_SUBSCRIPTION_COUNT]) {
        ++header[H_SUBSCRIPTION_COUNT];
    }
    int *row = state.actions->subscriptions + index * SUB_WORDS;
    for (int word = 0; word < SUB_WORDS; ++word) {
        row[word] = 0;
    }
    row[SUB_ACTIVE] = row[SUB_ENABLED] = 1;
    row[SUB_SOURCE_BINDING] = binding;
    row[SUB_SOURCE] = frame[FR_SOURCE];
    row[SUB_INCARNATION] = frame[FR_INCARNATION];
    row[SUB_CONTROLLER] = frame[FR_CONTROLLER];
    row[SUB_ABILITY] = ability;
    row[SUB_EVENT] = EV_ATTACK_DECLARED;
    row[SUB_FROM_ZONE] = row[SUB_TO_ZONE] = row[SUB_CREATURE] = -1;
    row[SUB_PROGRAM] = program;
    row[SUB_HISTORY_TURN] = header[H_TURN];
    return true;
}

__device__ bool effect_modify_event_subject(const EffectState &state, int power, int toughness) {
    const int *frame = effect_frame(state);
    int slot = frame[FR_EVENT_SUBJECT], incarnation = frame[FR_EVENT_SUBJECT_INCARNATION];
    if (!live_source(state.objects, slot, incarnation, state.slots)) {
        return true;
    }
    const int *stats = state.stats + slot * STAT_WORDS;
    if (!current_pt_known(stats) || stats[STAT_INCARNATION] != incarnation) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    if (!write_until_end_effect(state.header, state.effects, slot, incarnation, FX_KIND_ADDITIVE,
            power, toughness, 0)) {
        return false;
    }
    trace(state.header, state.logs, T_MODIFIER, slot, incarnation, frame[FR_INSTANCE], power,
        toughness, frame[FR_EVENT_GROUP], state.tracing);
    return effect_target_recalculate(state);
}

// CR603.7e: resolve-time controller and exact named source lifetime, repeating
// until cleanup. Queued frames remain independent after the occurrence.
__device__ bool effect_register_source_combat_draw(
    const EffectState &state, int program, int ability) {
    int *header = state.header;
    const int *frame = effect_frame(state);
    if (program < 0 || program >= state.actions->source_info->program_count || ability <= 0 ||
        frame[FR_CONTROLLER] < 0 || frame[FR_CONTROLLER] >= PLAYER_COUNT || header[H_TURN] < 0) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    int index = 0;
    for (; index < header[H_SUBSCRIPTION_COUNT]; ++index) {
        const int *row = state.actions->subscriptions + index * SUB_WORDS;
        if (row[SUB_SOURCE_BINDING] == BIND_DELAYED_SOURCE_COMBAT_DRAW && !row[SUB_ENABLED]) {
            break;
        }
    }
    if (index == SUBSCRIPTIONS) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    if (index == header[H_SUBSCRIPTION_COUNT]) {
        ++header[H_SUBSCRIPTION_COUNT];
    }
    int *row = state.actions->subscriptions + index * SUB_WORDS;
    for (int word = 0; word < SUB_WORDS; ++word) {
        row[word] = 0;
    }
    row[SUB_ACTIVE] = row[SUB_ENABLED] = 1;
    row[SUB_SOURCE_BINDING] = BIND_DELAYED_SOURCE_COMBAT_DRAW;
    row[SUB_SOURCE] = frame[FR_SOURCE];
    row[SUB_INCARNATION] = frame[FR_INCARNATION];
    row[SUB_CONTROLLER] = frame[FR_CONTROLLER];
    row[SUB_ABILITY] = ability;
    row[SUB_EVENT] = EV_COMBAT_DAMAGE_PLAYER;
    row[SUB_FROM_ZONE] = row[SUB_TO_ZONE] = row[SUB_CREATURE] = -1;
    row[SUB_PROGRAM] = program;
    row[SUB_HISTORY_TURN] = header[H_TURN];
    return true;
}

// CR722: determine all eligible current controlled creatures, reserve the whole
// group's copies/subscriptions/events, then commit without searching a changed world.
__device__ bool effect_prepare_controller_creatures(const EffectState &state) {
    const ActionState &actions = *state.actions;
    int controller = effect_frame(state)[FR_CONTROLLER];
    int sources[EVENTS], copies[EVENTS], faces[EVENTS];
    int count = 0, subscriptions = 0;
    for (int source = 1; source < state.slots; ++source) {
        const int *object = state.objects + source * OBJECT_WORDS;
        int membership = controller_creature_membership(object, controller);
        if (!membership) {
            continue;
        }
        if (membership < 0) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
        const int *definition = card_definition(actions, object[F_DEFINITION]);
        if (!definition) {
            fail(state.header, ERR_UNSUPPORTED);
            return false;
        }
        if (!definition[CARD_PREPARED_FACE]) {
            continue;
        }
        int prepared = 0;
        if (!read_source_information(*actions.source_info, source, object[F_INCARNATION],
                state.slots, SOURCE_PROPERTY_PREPARED, prepared)) {
            return false;
        }
        if (prepared) {
            continue;
        }
        if (count == EVENTS) {
            fail(state.header, ERR_CAPACITY);
            return false;
        }
        const int *face = card_definition(actions, definition[CARD_PREPARED_FACE]);
        if (!face || face[CARD_CAST_PROFILE] != CAST_PROFILE_PREPARED_ONLY) {
            fail(state.header, ERR_PROGRAM);
            return false;
        }
        int slot = 0;
        for (int candidate = 1; candidate < state.slots; ++candidate) {
            bool used = false;
            for (int earlier = 0; earlier < count; ++earlier) {
                used |= copies[earlier] == candidate;
            }
            if (!used && vacant_object_slot(actions, candidate)) {
                slot = candidate;
                break;
            }
        }
        if (!slot) {
            fail(state.header, ERR_CAPACITY);
            return false;
        }
        subscriptions += required_subscriptions(actions, slot, face[CARD_DEFINITION]);
        sources[count] = source;
        copies[count] = slot;
        faces[count++] = face[CARD_DEFINITION];
    }
    if (subscriptions > SUBSCRIPTIONS - state.header[H_SUBSCRIPTION_COUNT]) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    if (!count) {
        return true;
    }
    begin_turn_events(state.header, CONT_RESOLVE_EFFECT);
    for (int index = 0; index < count; ++index) {
        commit_reserved_preparation(
            actions, sources[index], copies[index], card_definition(actions, faces[index]));
    }
    state.header[H_MODE] = M_MATCH;
    return true;
}

// The source/target selector is rule data. Entry options belong to the same
// prepared transaction as printed counters, replacements, ETB and SBA state.
__device__ bool effect_return_graveyard_with_counters(
    const EffectState &state, int self, int amount) {
    const int *frame = effect_frame(state);
    if ((self != 0 && self != 1) || amount < 0) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    if (!self && no_target_selected(frame)) {
        return true;
    }
    int slot = frame[self ? FR_SOURCE : FR_TARGET];
    int incarnation = frame[self ? FR_INCARNATION : FR_TARGET_INCARNATION];
    if (!source_in_zone(state.objects, slot, incarnation, state.slots, Z_GRAVEYARD)) {
        return true; // A later source incarnation is never substituted.
    }
    const int *object = state.objects + slot * OBJECT_WORDS;
    if (object[F_TOKEN] != 0 || object[F_SPELL_COPY] != 0 || object[F_OWNER] < 0 ||
        object[F_OWNER] >= PLAYER_COUNT) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    EntryReservations reservations = {};
    PreparedPermanentEntry entry;
    if (!prepare_ordinary_entry(
            *state.actions, slot, object[F_OWNER], reservations, entry, nullptr, amount, self) ||
        !validate_entry_reservations(*state.actions, reservations)) {
        return false;
    }
    begin_turn_events(state.header, CONT_RESOLVE_EFFECT);
    commit_ordinary_entry(
        *state.actions, entry, state.header[H_BOUNDARY_GROUP], frame[FR_INSTANCE]);
    return state.header[H_MODE] != M_ERROR;
}

// CR114: an emblem is an independent colorless command-zone noncard object.
// It has neither the walker's characteristics nor a battlefield lifetime.
// Program/ability identity is supplied by the creating effect, not a fake card.
__device__ int *create_independent_emblem(const EffectState &state, int controller) {
    int *header = state.header;
    int slot = 1;
    while (slot < state.slots && !vacant_object_slot(*state.actions, slot)) {
        ++slot;
    }
    if (slot == state.slots || header[H_SUBSCRIPTION_COUNT] == SUBSCRIPTIONS ||
        state.objects[slot * OBJECT_WORDS + F_INCARNATION] == 2147483647) {
        fail(header, ERR_CAPACITY);
        return nullptr;
    }
    int *object = state.objects + slot * OBJECT_WORDS;
    int incarnation = object[F_INCARNATION] + 1;
    for (int word = 0; word < OBJECT_WORDS; ++word) {
        object[word] = 0;
    }
    object[F_INCARNATION] = incarnation;
    object[F_ZONE] = Z_COMMAND;
    object[F_OWNER] = object[F_CONTROLLER] = controller;
    int *stats = state.stats + slot * STAT_WORDS;
    for (int word = 0; word < STAT_WORDS; ++word) {
        stats[word] = 0;
    }
    stats[STAT_INCARNATION] = incarnation;
    stats[STAT_KEYWORDS_KNOWN] = 1;
    stats[STAT_CREATURE_TYPES_KNOWN] = 1;
    stats[STAT_PLANESWALKER_TYPES_KNOWN] = 1;
    int *row = state.actions->subscriptions + header[H_SUBSCRIPTION_COUNT]++ * SUB_WORDS;
    for (int word = 0; word < SUB_WORDS; ++word) {
        row[word] = 0;
    }
    row[SUB_SOURCE] = slot;
    row[SUB_INCARNATION] = incarnation;
    row[SUB_SOURCE_ZONE] = Z_COMMAND;
    row[SUB_ACTIVE] = row[SUB_ENABLED] = 1;
    row[SUB_CONTROLLER] = controller;
    return row;
}

__device__ bool effect_create_cast_emblem(
    const EffectState &state, int program, int ability, int target_filter) {
    int *header = state.header;
    int controller = effect_frame(state)[FR_CONTROLLER];
    if (program < 0 || program >= state.actions->source_info->program_count || ability <= 0 ||
        controller < 0 || controller >= PLAYER_COUNT) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    int *row = create_independent_emblem(state, controller);
    if (!row) {
        return false;
    }
    row[SUB_ABILITY] = ability;
    row[SUB_EVENT] = EV_SPELL_CAST;
    row[SUB_RELATION] = REL_ACTOR_CONTROLLER;
    row[SUB_FROM_ZONE] = row[SUB_TO_ZONE] = row[SUB_CREATURE] = row[SUB_TURN_STEP] = -1;
    row[SUB_PROGRAM] = program;
    row[SUB_TARGET_FILTER] = target_filter;
    return true;
}

__device__ bool effect_create_cast_damage_emblem(
    const EffectState &state, int program, int ability) {
    return effect_create_cast_emblem(state, program, ability, TARGET_FILTER_ANY_TARGET);
}

// Persistent layer-7c modifier; recipients are queried at evaluation time.
__device__ bool effect_create_creature_boost_emblem(
    const EffectState &state, int ability, int amount) {
    int controller = effect_frame(state)[FR_CONTROLLER];
    if (ability <= 0 || amount <= 0 || controller < 0 || controller >= PLAYER_COUNT) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    int *row = create_independent_emblem(state, controller);
    if (!row) {
        return false;
    }
    row[SUB_ABILITY] = ability;
    row[SUB_STATIC_RULE] = STATIC_CONTROLLER_CREATURE_STATS;
    row[SUB_STATIC_VALUE] = row[SUB_CONDITION_MIN] = amount;
    return true;
}

// CR118.11/118.12: lawful payment is an explicit result; actual replacement
// destinations do not decide whether the chosen resolution cost was paid.
__device__ bool effect_may_exile_self_and_named_graveyard(
    const EffectState &state, int name_key, int count) {
    const ActionState &actions = *state.actions;
    int *header = state.header;
    const int *frame = effect_frame(state);
    int player = frame[FR_CONTROLLER], source = frame[FR_SOURCE];
    if (name_key <= 0 || count <= 0 || count >= EVENTS || player < 0 || player >= PLAYER_COUNT) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    if (!frame[FR_SPELL] ||
        !source_in_zone(state.objects, source, frame[FR_INCARNATION], state.slots, Z_STACK)) {
        fail(header, ERR_STALE);
        return false;
    }
    if (!header[H_CHOICE_KIND]) {
        int available = 0;
        for (int slot = 1; slot < state.slots; ++slot) {
            int member = named_graveyard_cost_member(actions, slot, name_key, player);
            if (member < 0) {
                fail(header, ERR_UNKNOWN);
                return false;
            }
            actions.choice_options[slot] =
                member ? state.objects[slot * OBJECT_WORDS + F_INCARNATION] : 0;
            available += member;
        }
        header[H_VALUE] = 0;
        if (available < count) {
            return true;
        }
        if (!begin_resolution_choice(actions, CHOICE_KIND_NAMED_GRAVEYARD_EXILE_COST, player,
                frame[FR_INSTANCE], source, frame[FR_INCARNATION])) {
            return false;
        }
        header[H_CHOICE_FILTER] = count;
        header[H_CHOICE_DEFINITION] = name_key;
        header[H_CHOICE_ANSWER] = 0;
        return false;
    }
    if (header[H_CHOICE_KIND] != CHOICE_KIND_NAMED_GRAVEYARD_EXILE_COST ||
        header[H_CHOICE_FRAME] != frame[FR_INSTANCE] || header[H_CHOICE_PLAYER] != player ||
        header[H_CHOICE_SUBJECT] != source ||
        header[H_CHOICE_SUBJECT_INCARNATION] != frame[FR_INCARNATION] ||
        header[H_CHOICE_FILTER] != count || header[H_CHOICE_DEFINITION] != name_key) {
        fail(header, ERR_STALE);
        return false;
    }
    if (header[H_CHOICE_ANSWER] == -2) {
        finish_resolution_choice(header);
        header[H_VALUE] = 0;
        return true;
    }
    if (header[H_CHOICE_ANSWER] < count) {
        header[H_MODE] = M_OBJECT_CHOICE;
        return false;
    }
    int selected = 0, departures = 0;
    for (int slot = 1; slot < state.slots; ++slot) {
        bool self = slot == source;
        if (!self && actions.choice_options[slot] >= 0) {
            continue;
        }
        const int *object = state.objects + slot * OBJECT_WORDS;
        if (!self && (object[F_INCARNATION] != -actions.choice_options[slot] ||
                         named_graveyard_cost_member(actions, slot, name_key, player) != 1)) {
            fail(header, ERR_STALE);
            return false;
        }
        selected += !self;
        if (object[F_OWNER] < 0 || object[F_CREATURE] < 0 || object[F_TOKEN] < 0 ||
            object[F_SPELL_COPY] < 0) {
            fail(header, ERR_UNKNOWN);
            return false;
        }
        if (object[F_INCARNATION] >= 2147483646 || header[H_BOUNDARY_GROUP] == 2147483647) {
            fail(header, ERR_CAPACITY);
            return false;
        }
        if (!validate_zone_movement(header, object, Z_EXILE, actions.source_info)) {
            return false;
        }
        departures += required_departure_facts(*actions.source_info, slot);
    }
    if (selected != count || header[H_CHOICE_ANSWER] != count) {
        fail(header, ERR_COMMAND);
        return false;
    }
    if (!preflight_source_fact_space(*actions.source_info, departures)) {
        return false;
    }
    preserve_departing_spell(*actions.source_info, actions.spell_copy_snapshots, frame);
    finish_resolution_choice(header);
    header[H_VALUE] = 1;
    ++header[H_BOUNDARY_GROUP];
    begin_turn_events(header, CONT_RESOLVE_EFFECT);
    for (int slot = 1; slot < state.slots; ++slot) {
        if (slot == source || actions.choice_options[slot] < 0) {
            move_object(header, state.objects, state.events, slot, Z_EXILE,
                header[H_BOUNDARY_GROUP], state.logs, state.tracing, actions.source_info);
            if (header[H_MODE] == M_ERROR) {
                return false;
            }
        }
    }
    header[H_MODE] = M_MATCH;
    return true;
}

// Fixed production with a spending restriction, preflighted before pool mutation.
__device__ bool effect_add_restricted_mana(
    const EffectState &state, int color, int amount, int restriction) {
    int player = effect_frame(state)[FR_CONTROLLER];
    if (player < 0 || player >= PLAYER_COUNT || color < 0 || color >= MANA_TYPE_COUNT ||
        amount <= 0 || state.mana[player * MANA_TYPE_COUNT + color] < 0 ||
        state.mana[player * MANA_TYPE_COUNT + color] > 2147483647 - amount) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    if (!add_restricted_mana(
            state.header, state.actions->restricted_mana, player, color, restriction, amount)) {
        return false;
    }
    state.header[H_VALUE] = amount;
    return effect_add_mana(state, color, restriction);
}

__device__ bool effect_target_chosen_x_counter(const EffectState &state, int field) {
    return effect_target_counter(state, field, effect_frame(state)[FR_CHOSEN_X]);
}

// The resolved ability's controller owns this source-independent grant. Reuse
// one bounded effect row; the negative recipient encodes player, not an object.
__device__ bool effect_grant_next_spell_uncounterable(const EffectState &state) {
    int player = effect_frame(state)[FR_CONTROLLER];
    if (player < 0 || player >= PLAYER_COUNT || state.header[H_TURN] < 0) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    return write_until_end_effect(
        state.header, state.effects, -(player + 2), 0, FX_KIND_NEXT_SPELL_UNCOUNTERABLE, 0, 0, 0);
}

// The resolved trigger is independent of its source. Only the exact selected
// graveyard lifetime receives the mana-cost alternative until cleanup.
__device__ bool effect_grant_target_mana_cost_flashback(const EffectState &state) {
    const int *frame = effect_frame(state);
    if (!source_in_zone(state.objects, frame[FR_TARGET], frame[FR_TARGET_INCARNATION], state.slots,
            Z_GRAVEYARD)) {
        fail(state.header, ERR_STALE);
        return false;
    }
    return write_until_end_effect(state.header, state.effects, frame[FR_TARGET],
        frame[FR_TARGET_INCARNATION], FX_KIND_GRAVEYARD_MANA_COST_FLASHBACK, 0, 0, 0);
}

// CR603.7/605.1b: retain the resolving controller and original source lifetime,
// independently of front/copy departure or slot reuse. Cleanup owns expiration.
__device__ bool effect_grant_mountain_tap_red_mana(const EffectState &state, int ability) {
    const int *frame = effect_frame(state);
    int player = frame[FR_CONTROLLER];
    if (player < 0 || player >= PLAYER_COUNT || state.header[H_TURN] < 0 || ability <= 0 ||
        frame[FR_SOURCE] <= 0 || frame[FR_SOURCE] >= state.slots || frame[FR_INCARNATION] <= 0) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    return write_until_end_effect(state.header, state.effects, -(player + 2), frame[FR_INCARNATION],
        FX_KIND_MOUNTAIN_TAP_RED_MANA, frame[FR_SOURCE], 0, ability);
}

// One tap instruction preflights every remaining legal member of the target set.
// Counter placement is a subsequent instruction and keeps its own atomicity.
__device__ bool effect_tap_target_group(const EffectState &state) {
    const int *frame = effect_frame(state);
    int count = 0;
    for (int role = 0; role < TARGET_ROLES; ++role) {
        int view[FRAME_WORDS];
        target_role_frame(frame, role, view);
        if (!view[FR_TARGET_FILTER] || no_target_selected(view)) {
            continue;
        }
        int slot = view[FR_TARGET];
        if (!source_in_zone(
                state.objects, slot, view[FR_TARGET_INCARNATION], state.slots, Z_BATTLEFIELD)) {
            fail(state.header, ERR_STALE);
            return false;
        }
        int tapped = state.objects[slot * OBJECT_WORDS + F_TAPPED];
        if (tapped != 0 && tapped != 1) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
        count += tapped == 0;
    }
    if (!count) {
        return true;
    }
    if (count > EVENTS) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    begin_turn_events(state.header, CONT_RESOLVE_EFFECT);
    for (int role = 0; role < TARGET_ROLES; ++role) {
        int view[FRAME_WORDS];
        target_role_frame(frame, role, view);
        if (!view[FR_TARGET_FILTER] || no_target_selected(view)) {
            continue;
        }
        int *object = state.objects + view[FR_TARGET] * OBJECT_WORDS;
        if (!object[F_TAPPED]) {
            object[F_TAPPED] = 1;
            turn_event(state.header, state.events, EV_TAPPED, view[FR_TARGET],
                view[FR_TARGET_INCARNATION], object[F_CONTROLLER], object[F_CREATURE]);
        }
    }
    state.header[H_MODE] = M_MATCH;
    return true;
}

// Independent of damage amount and source lifetime (CR 611.2a). The caller
// checked target legality at resolution; later deaths do not recheck it.
__device__ bool effect_grant_target_dies_exile_this_turn(const EffectState &state) {
    const int *frame = effect_frame(state);
    if (no_target_selected(frame)) {
        return true;
    }
    return write_until_end_effect(state.header, state.effects, frame[FR_TARGET],
        frame[FR_TARGET_INCARNATION], FX_KIND_DIES_EXILE_THIS_TURN, 0, 0, 0);
}

// The delayed listener has no continuing dependency on the creating permanent.
__device__ bool effect_register_attack_defense(const EffectState &state, int program, int ability) {
    return register_attack_listener(state, program, ability, BIND_DELAYED_ATTACK_DEFENSE);
}

__device__ bool effect_register_opponent_attack_grant(
    const EffectState &state, int program, int ability) {
    return register_attack_listener(state, program, ability, BIND_DELAYED_OPPONENT_ATTACK_GRANT);
}

// Consume frame-owned immutable attack membership, not current combat membership.
__device__ bool effect_grant_attack_cohort(const EffectState &state, int amount, int keywords) {
    const int *frame = effect_frame(state);
    int count = 0;
    for (int i = 0; i < EFFECTS; ++i) {
        const int *row = state.effects + i * EFFECT_WORDS;
        if (!row[FX_ACTIVE] || row[FX_KIND] != FX_KIND_PENDING_ATTACK_RECIPIENT ||
            row[FX_POWER] != frame[FR_INSTANCE]) {
            continue;
        }
        if (!live_source(state.objects, row[FX_TARGET], row[FX_INCARNATION], state.slots)) {
            continue;
        }
        const int *stat = state.stats + row[FX_TARGET] * STAT_WORDS;
        if (stat[STAT_INCARNATION] != row[FX_INCARNATION] || !current_pt_known(stat) ||
            !current_keywords_known(stat)) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
        if ((long long)stat[STAT_POWER] + amount > 2147483647LL ||
            (long long)stat[STAT_TOUGHNESS] + amount > 2147483647LL) {
            fail(state.header, ERR_CAPACITY);
            return false;
        }
        ++count;
    }
    if (!can_allocate_timestamps(state.header, count)) {
        return false;
    }
    for (int i = 0; i < EFFECTS; ++i) {
        int *row = state.effects + i * EFFECT_WORDS;
        if (!row[FX_ACTIVE] || row[FX_KIND] != FX_KIND_PENDING_ATTACK_RECIPIENT ||
            row[FX_POWER] != frame[FR_INSTANCE]) {
            continue;
        }
        if (!live_source(state.objects, row[FX_TARGET], row[FX_INCARNATION], state.slots)) {
            row[FX_ACTIVE] = 0;
            continue;
        }
        row[FX_KIND] = FX_KIND_ADDITIVE;
        row[FX_POWER] = row[FX_TOUGHNESS] = amount;
        row[FX_KEYWORDS] = keywords;
        row[FX_TURN] = state.header[H_TURN];
        row[FX_TIMESTAMP] = ++state.header[H_EFFECT_TIMESTAMP];
        trace(state.header, state.logs, T_MODIFIER, row[FX_TARGET], row[FX_INCARNATION],
            frame[FR_INSTANCE], amount, amount, frame[FR_EVENT_GROUP], state.tracing);
    }
    return effect_target_recalculate(state);
}

__device__ bool effect_untap_target_role(const EffectState &state, int role) {
    if (role < 0 || role > 1) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    int view[FRAME_WORDS];
    target_role_frame(effect_frame(state), role, view);
    if (!view[FR_TARGET_FILTER] || no_target_selected(view)) {
        return true;
    }
    if (!live_source(state.objects, view[FR_TARGET], view[FR_TARGET_INCARNATION], state.slots)) {
        return true;
    }
    return effect_untap_permanent(state, view[FR_TARGET]);
}

__device__ bool effect_read_controller_graveyard_max_mana_value(const EffectState &state) {
    const int *frame = effect_frame(state);
    // No selected target means there is no counter operation or unknown query.
    if (no_target_selected(frame)) {
        state.header[H_VALUE] = 0;
        return true;
    }
    int player = frame[FR_CONTROLLER], maximum = 0;
    if (player < 0 || player >= PLAYER_COUNT) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    PublicCardTypesView definitions = {state.actions->definitions, state.actions->definition_count};
    for (int slot = 1; slot < state.slots; ++slot) {
        const int *object = state.objects + slot * OBJECT_WORDS;
        if (object[F_ZONE] != Z_GRAVEYARD || object[F_TOKEN] > 0 || object[F_SPELL_COPY] > 0 ||
            (object[F_OWNER] >= 0 && object[F_OWNER] != player)) {
            continue;
        }
        int value = graveyard_card_mana_value(object, state.stats + slot * STAT_WORDS, definitions);
        if (object[F_OWNER] < 0 || object[F_TOKEN] < 0 || object[F_SPELL_COPY] < 0 || value < 0) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
        maximum = max(maximum, value);
    }
    state.header[H_VALUE] = maximum;
    return true;
}

__device__ bool effect_target_counter_value(const EffectState &state, int field) {
    return effect_target_counter(state, field, state.header[H_VALUE]);
}

__device__ bool effect_copy_source_target_until_end(const EffectState &state) {
    const int *frame = effect_frame(state);
    return copy_permanent_until_end(*state.actions, frame[FR_SOURCE], frame[FR_INCARNATION],
        frame[FR_TARGET], frame[FR_TARGET_INCARNATION]);
}

__device__ bool effect_grant_controller_legend_exempt(const EffectState &state) {
    int player = effect_frame(state)[FR_CONTROLLER];
    return write_until_end_effect(
        state.header, state.effects, -(player + 2), 0, FX_KIND_PLAYER_LEGEND_EXEMPT, 0, 0, 0);
}

__device__ bool effect_copy_source_token_delayed(
    const EffectState &state, int program, int ability) {
    const int *frame = effect_frame(state);
    return create_source_token_copy(*state.actions, frame[FR_SOURCE], frame[FR_INCARNATION],
        frame[FR_CONTROLLER], frame[FR_INSTANCE], state.effects, KW_HASTE, program, ability);
}

__device__ bool effect_exile_delayed_token(const EffectState &state) {
    const int *frame = effect_frame(state);
    int slot = frame[FR_EVENT_SUBJECT], incarnation = frame[FR_EVENT_SUBJECT_INCARNATION];
    if (!live_source(state.objects, slot, incarnation, state.slots)) {
        return true;
    }
    if (state.header[H_BOUNDARY_GROUP] == 2147483647) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    if (!validate_zone_movement(state.header, state.objects + slot * OBJECT_WORDS, Z_EXILE,
            state.actions->source_info) ||
        !preflight_source_fact_space(*state.actions->source_info,
            required_departure_facts(*state.actions->source_info, slot))) {
        return false;
    }
    begin_turn_events(state.header, CONT_RESOLVE_EFFECT);
    ++state.header[H_BOUNDARY_GROUP];
    move_object(state.header, state.objects, state.events, slot, Z_EXILE,
        state.header[H_BOUNDARY_GROUP], state.logs, state.tracing, state.actions->source_info);
    if (state.header[H_MODE] != M_ERROR) {
        state.header[H_MODE] = M_MATCH;
    }
    return state.header[H_MODE] != M_ERROR;
}

// CR701.21: current land membership at resolution; stun replaces untapping.
__device__ bool effect_untap_controller_types(const EffectState &state, int types) {
    int player = effect_frame(state)[FR_CONTROLLER];
    if (player < 0 || player >= PLAYER_COUNT || types <= 0) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    int count = 0, transitions = 0;
    for (int slot = 1; slot < state.slots; ++slot) {
        const int *object = state.objects + slot * OBJECT_WORDS;
        const int *stats = state.stats + slot * STAT_WORDS;
        if ((object[F_ZONE] >= 0 && object[F_ZONE] != Z_BATTLEFIELD) ||
            (object[F_CONTROLLER] >= 0 && object[F_CONTROLLER] != player) ||
            object[F_TAPPED] == 0) {
            continue;
        }
        int current = stats[STAT_INCARNATION] == object[F_INCARNATION] ? stats[STAT_TYPES] : -1;
        if (current >= 0 && !(current & types)) {
            continue;
        }
        if (object[F_ZONE] < 0 || object[F_CONTROLLER] < 0 || current < 0 ||
            object[F_TAPPED] != 1 || object[F_STUN_COUNTERS] < 0 ||
            (!object[F_STUN_COUNTERS] && object[F_CREATURE] < 0)) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
        count += object[F_STUN_COUNTERS] == 0;
        ++transitions;
    }
    if (count > EVENTS || (state.tracing && transitions > TRACES - state.header[H_TRACE_COUNT])) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    if (!transitions) {
        return true;
    }
    begin_turn_events(state.header, CONT_RESOLVE_EFFECT);
    for (int slot = 1; slot < state.slots; ++slot) {
        int *object = state.objects + slot * OBJECT_WORDS;
        const int *stats = state.stats + slot * STAT_WORDS;
        if (object[F_ZONE] != Z_BATTLEFIELD || object[F_CONTROLLER] != player ||
            object[F_TAPPED] != 1 || !(stats[STAT_TYPES] & types)) {
            continue;
        }
        if (object[F_STUN_COUNTERS]) {
            --object[F_STUN_COUNTERS];
            trace(state.header, state.logs, T_COUNTER, slot, object[F_INCARNATION],
                effect_frame(state)[FR_INSTANCE], -1, object[F_STUN_COUNTERS],
                effect_frame(state)[FR_EVENT_GROUP], state.tracing);
        } else {
            commit_untap(state.header, state.objects, state.events, slot, state.logs, state.tracing,
                effect_frame(state)[FR_INSTANCE]);
        }
    }
    state.header[H_MODE] = M_MATCH;
    return true;
}

__device__ bool effect_counter_unless_sacrifice(const EffectState &state, int count) {
    if (count <= 0 || count >= 2147483647) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    return request_unless_payment(*state.actions, -(count + UNLESS_COST_SACRIFICE_OFFSET), 1);
}

// The self-exile was an activation cost: CR400.7h follows precisely that
// successful hand->exile incarnation. Grant and permission have separate lives.
__device__ bool effect_grant_land_mana_until_exile_cast(const EffectState &state, int ability) {
    const int *frame = effect_frame(state);
    int source = frame[FR_SOURCE], land = frame[FR_TARGET];
    if (!live_source(state.objects, land, frame[FR_TARGET_INCARNATION], state.slots)) {
        return true;
    }
    if (source <= 0 || source >= state.slots || frame[FR_INCARNATION] >= 2147483647 ||
        ability <= 0) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    int exiled_incarnation = frame[FR_INCARNATION] + 1;
    bool exiled = source_in_zone(state.objects, source, exiled_incarnation, state.slots, Z_EXILE);
    int needed = 1 + exiled, free[2] = {}, count = 0;
    for (int index = 0; index < EFFECTS && count < needed; ++index) {
        if (!state.effects[index * EFFECT_WORDS + FX_ACTIVE]) {
            free[count++] = index;
        }
    }
    if (count < needed || !can_allocate_timestamps(state.header, 1)) {
        if (state.header[H_MODE] != M_ERROR) {
            fail(state.header, ERR_CAPACITY);
        }
        return false;
    }
    int *grant = state.effects + free[0] * EFFECT_WORDS;
    for (int word = 0; word < EFFECT_WORDS; ++word) {
        grant[word] = 0;
    }
    grant[FX_ACTIVE] = 1;
    grant[FX_KIND] = FX_KIND_LINKED_LAND_MANA;
    grant[FX_TARGET] = land;
    grant[FX_INCARNATION] = frame[FR_TARGET_INCARNATION];
    grant[FX_POWER] = source;
    grant[FX_TOUGHNESS] = exiled_incarnation;
    grant[FX_KEYWORDS] = ability;
    grant[FX_TIMESTAMP] = ++state.header[H_EFFECT_TIMESTAMP];
    if (exiled) {
        int *permission = state.effects + free[1] * EFFECT_WORDS;
        for (int word = 0; word < EFFECT_WORDS; ++word) {
            permission[word] = 0;
        }
        permission[FX_ACTIVE] = 1;
        permission[FX_KIND] = FX_KIND_EXILE_CAST_PERMISSION;
        permission[FX_TARGET] = source;
        permission[FX_INCARNATION] = exiled_incarnation;
        permission[FX_POWER] = frame[FR_CONTROLLER];
    }
    return true;
}

// Current controlled permanents, excluding exactly the triggering source's
// lifetime. A returned source is a different object and contributes normally.
// Resolve the union once, then reuse the ordinary sequential draw instruction.
__device__ bool effect_read_controlled_other_types_colors(const EffectState &state, int types) {
    const int *frame = effect_frame(state);
    int player = frame[FR_CONTROLLER], colors = 0;
    bool unknown = false;
    if (player < 0 || player >= PLAYER_COUNT || types <= 0) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    const SourceInfoState &info = *state.actions->source_info;
    PublicCardTypesView definitions = {info.definitions, info.definition_count, info.colors};
    for (int slot = 1; slot < state.slots; ++slot) {
        const int *object = state.objects + slot * OBJECT_WORDS;
        if ((slot == frame[FR_SOURCE] && object[F_INCARNATION] == frame[FR_INCARNATION]) ||
            (object[F_ZONE] >= 0 && object[F_ZONE] != Z_BATTLEFIELD) ||
            (object[F_CONTROLLER] >= 0 && object[F_CONTROLLER] != player)) {
            continue;
        }
        const int *stats = state.stats + slot * STAT_WORDS;
        int current_types =
            stats[STAT_INCARNATION] == object[F_INCARNATION] ? stats[STAT_TYPES] : -1;
        if (current_types >= 0 && (current_types & types) != types) {
            continue;
        }
        int current_colors = current_public_colors(object, definitions, stats);
        if (current_colors == 0) {
            continue;
        }
        if (object[F_ZONE] != Z_BATTLEFIELD || object[F_CONTROLLER] != player ||
            current_types < 0 || current_colors < 0) {
            unknown = true;
            continue;
        }
        colors |= current_colors;
    }
    if (unknown && colors != 31) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    state.header[H_VALUE] = __popc((unsigned int)colors);
    return true;
}

__device__ bool effect_read_target_player_library_graveyard_history(const EffectState &state) {
    const int *frame = effect_frame(state);
    int player = target_player(frame[FR_TARGET]);
    if (player < 0 || player >= PLAYER_COUNT) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    int count = state.header[H_LIBRARY_GRAVEYARD_CARDS0 + player];
    if (count < 0) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    state.header[H_VALUE] = count;
    return true;
}

// The modifier survives cleanup and expires at the resolving controller's next
// turn boundary. Existing effect storage keeps the independently bound lifetime.
__device__ bool effect_modify_target_until_next_turn(
    const EffectState &state, int power, int toughness) {
    if (no_target_selected(effect_frame(state))) {
        return true;
    }
    int controller = effect_frame(state)[FR_CONTROLLER];
    if (controller < 0 || controller >= PLAYER_COUNT || state.header[H_TURN] < 0 ||
        state.header[H_TURN] > (2147483647 - controller) / PLAYER_COUNT) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    if (!effect_target_known(state)) {
        return false;
    }
    const int *frame = effect_frame(state);
    if (!write_until_end_effect(state.header, state.effects, frame[FR_TARGET],
            frame[FR_TARGET_INCARNATION], FX_KIND_ADDITIVE_UNTIL_NEXT_TURN, power, toughness, 0)) {
        return false;
    }
    for (int index = 0; index < EFFECTS; ++index) {
        int *effect = state.effects + index * EFFECT_WORDS;
        if (effect[FX_ACTIVE] && effect[FX_TIMESTAMP] == state.header[H_EFFECT_TIMESTAMP]) {
            effect[FX_TURN] = state.header[H_TURN] * PLAYER_COUNT + controller;
        }
    }
    trace(state.header, state.logs, T_MODIFIER, frame[FR_TARGET], frame[FR_TARGET_INCARNATION],
        frame[FR_INSTANCE], power, toughness, frame[FR_EVENT_GROUP], state.tracing);
    return effect_target_recalculate(state);
}

// CR101.4/701.17: APNAP choices precede simultaneous movement. The two existing
// grouped-choice scratch words belong to this instruction until both choices
// commit; -1 incarnation represents a completed empty first choice.
__device__ bool effect_each_player_sacrifice_type(const EffectState &state, int types) {
    int *header = state.header;
    int *frame = effect_frame(state);
    if (types != TYPE_CREATURE || header[H_ACTIVE] < 0 || header[H_ACTIVE] >= PLAYER_COUNT) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    bool first_done = frame[GROUP_CHOICE_FIRST_INCARNATION] != 0;
    int player = first_done ? 1 - header[H_ACTIVE] : header[H_ACTIVE];
    int selected = choose_resolution_object(*state.actions,
        OBJECT_CHOICE_FILTER_MANDATORY_CONTROLLED_TYPE, types, player, frame[FR_INSTANCE]);
    if (header[H_MODE] == M_OBJECT_CHOICE || selected < 0) {
        return false;
    }
    if (!first_done) {
        frame[GROUP_CHOICE_FIRST_SLOT] = selected;
        frame[GROUP_CHOICE_FIRST_INCARNATION] =
            selected ? state.objects[selected * OBJECT_WORDS + F_INCARNATION] : -1;
        return false;
    }
    int selections[2] = {frame[GROUP_CHOICE_FIRST_SLOT], selected};
    int facts = 0, count = 0;
    for (int index = 0; index < PLAYER_COUNT; ++index) {
        int slot = selections[index];
        if (!slot) {
            continue;
        }
        const int *object = state.objects + slot * OBJECT_WORDS;
        int controller = index ? 1 - header[H_ACTIVE] : header[H_ACTIVE];
        if (!live_source(state.objects, slot, object[F_INCARNATION], state.slots) ||
            object[F_CONTROLLER] != controller || object[F_OWNER] < 0 ||
            object[F_OWNER] >= PLAYER_COUNT || object[F_TOKEN] < 0 || object[F_CREATURE] < 0 ||
            (index == 0 && object[F_INCARNATION] != frame[GROUP_CHOICE_FIRST_INCARNATION])) {
            fail(header, ERR_STALE);
            return false;
        }
        if (object[F_INCARNATION] == 2147483647 ||
            !validate_zone_movement(header, object, Z_GRAVEYARD, state.actions->source_info)) {
            if (header[H_MODE] != M_ERROR) {
                fail(header, ERR_CAPACITY);
            }
            return false;
        }
        ++count;
        facts += required_departure_facts(*state.actions->source_info, slot);
    }
    if (2 * count > EVENTS || (count && header[H_BOUNDARY_GROUP] == 2147483647) ||
        (state.tracing && TRACES - header[H_TRACE_COUNT] < 2 * count)) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    if (!preflight_source_fact_space(*state.actions->source_info, facts)) {
        return false;
    }
    header[H_VALUE] = 0;
    for (int index = 0; index < PLAYER_COUNT; ++index) {
        if (selections[index] &&
            !retain_departing_source(*state.actions->source_info, selections[index])) {
            return false;
        }
    }
    if (count) {
        begin_turn_events(header, CONT_RESOLVE_EFFECT);
        ++header[H_BOUNDARY_GROUP];
    }
    for (int index = 0; index < PLAYER_COUNT; ++index) {
        int slot = selections[index];
        if (!slot) {
            continue;
        }
        const int *object = state.objects + slot * OBJECT_WORDS;
        int controller = object[F_CONTROLLER];
        turn_event(header, state.events, EV_SACRIFICED, slot, object[F_INCARNATION], controller,
            object[F_CREATURE]);
        int *sacrificed = state.events + (header[H_EVENT_COUNT] - 1) * EVENT_WORDS;
        int *movement = state.events + header[H_EVENT_COUNT]++ * EVENT_WORDS;
        capture_zone_movement(header, movement, object, slot, Z_GRAVEYARD, header[H_BOUNDARY_GROUP],
            state.actions->source_info);
        movement[E_TURN_STEP] = header[H_TURN_STEP];
        movement[E_TURN] = header[H_TURN];
        sacrificed[E_FROM_ZONE] = Z_BATTLEFIELD;
        sacrificed[E_TO_ZONE] = movement[E_TO_ZONE];
        sacrificed[E_ABILITY] = frame[FR_ABILITY];
        trace(header, state.logs, T_SACRIFICE, slot, object[F_INCARNATION], frame[FR_INSTANCE],
            frame[FR_ABILITY], 0, header[H_BOUNDARY_GROUP], state.tracing);
        header[H_VALUE] |= controller == frame[FR_CONTROLLER];
    }
    for (int index = 0; index < count; ++index) {
        commit_zone_movement(header, state.objects, state.events + (2 * index + 1) * EVENT_WORDS,
            state.logs, state.tracing);
    }
    frame[GROUP_CHOICE_FIRST_SLOT] = 0;
    frame[GROUP_CHOICE_FIRST_INCARNATION] = 0;
    if (count) {
        header[H_MODE] = M_MATCH;
    }
    return header[H_MODE] != M_ERROR;
}
