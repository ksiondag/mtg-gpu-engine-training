// Grouped look operations, retaining the existing one-card command contract. Decisions choose a destination; reconstruction facts
// identify/disclose an otherwise unknown top. Neither input grants permissions.
// Each card window has this named five-word layout; the retained first-card
// fields preserve the one-card observation ABI.
enum LookCardColumn {
    LC_SLOT = 0,
    LC_INCARNATION = 1,
    LC_DEFINITION = 2,
    LC_CREATURE = 3,
    LC_PUBLIC_DISCLOSURE = 4
};
static_assert(LS_INCARNATION == LS_TOP + LC_INCARNATION &&
                  LS_DEFINITION == LS_TOP + LC_DEFINITION && LS_CREATURE == LS_TOP + LC_CREATURE &&
                  LS_PUBLIC_DISCLOSURE == LS_TOP + LC_PUBLIC_DISCLOSURE &&
                  LS_SECOND_INCARNATION == LS_SECOND_TOP + LC_INCARNATION &&
                  LS_SECOND_DEFINITION == LS_SECOND_TOP + LC_DEFINITION &&
                  LS_SECOND_CREATURE == LS_SECOND_TOP + LC_CREATURE &&
                  LS_SECOND_PUBLIC_DISCLOSURE == LS_SECOND_TOP + LC_PUBLIC_DISCLOSURE,
    "Look card window must match the declared state fields");

__device__ int *look_card(int *look, int index) {
    return look + (index ? LS_SECOND_TOP : LS_TOP);
}

// Public surveil facts remain staged until their chosen movement. Certify the
// complete accumulated window virtually; no staged disclosure becomes a rank.
__device__ bool preflight_look_window(
    const EffectState &state, int *look, int replaced_index, int replaced_slot) {
    if (look[LS_AMOUNT] < 0 || look[LS_AMOUNT] > 2) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    int selected[2], count = 0, first_rank = 0;
    for (int index = 0; index < look[LS_AMOUNT]; ++index) {
        int slot = index == replaced_index ? replaced_slot : look_card(look, index)[LC_SLOT];
        if (!slot) {
            continue;
        }
        if (!count) {
            first_rank = index;
        }
        selected[count++] = slot;
    }
    return !count || preflight_library_positions(
                         *state.actions, look[LS_PLAYER], selected, first_rank, count);
}

__device__ bool apply_look_observation_at(const EffectState &state, int *look, int index) {
    if (!require_single_library_bank(state.header, look[LS_PLAYER])) {
        return false;
    }
    int *header = state.header;
    if (header[H_LOOK_OBSERVATION_INDEX] >= header[H_LOOK_OBSERVATION_COUNT]) {
        return false;
    }
    const int *input = state.actions->look_observations +
                       header[H_LOOK_OBSERVATION_INDEX] * LOOK_OBSERVATION_WORDS;
    int *card = look_card(look, index);
    int player = look[LS_PLAYER], slot = input[LOBS_SLOT];
    int definition = input[LOBS_DEFINITION], creature = input[LOBS_CREATURE];
    bool public_fact = input[LOBS_PUBLIC_DISCLOSURE] == 1;
    bool observer = header[H_VIEWER] >= 0 && header[H_VIEWER] != player;
    bool opaque = slot == 0 && definition == -1 && creature == -1 && !public_fact;
    if ((look[LS_KIND] != LOOK_SCRY && look[LS_KIND] != LOOK_SURVEIL) ||
        input[LOBS_PLAYER] != player || input[LOBS_PUBLIC_DISCLOSURE] < 0 ||
        input[LOBS_PUBLIC_DISCLOSURE] > 1 ||
        !((definition == -1 && creature == -1) ||
            (definition > 0 && (creature == 0 || creature == 1))) ||
        (public_fact && look[LS_KIND] != LOOK_SURVEIL) ||
        (definition > 0 && observer && !public_fact) || (opaque && (!observer || card[LC_SLOT]))) {
        fail(header, ERR_COMMAND);
        return false;
    }
    if (!opaque) {
        if (!source_in_zone(state.objects, slot, input[LOBS_INCARNATION], state.slots, Z_LIBRARY) ||
            state.objects[slot * OBJECT_WORDS + F_OWNER] != player ||
            (card[LC_SLOT] && card[LC_SLOT] != slot) || (index && look[LS_TOP] == slot)) {
            fail(header, ERR_STALE);
            return false;
        }
        if (!library_position_allowed(state.actions->turn_objects + slot * TURN_OBJECT_WORDS, index,
                look[LS_LIBRARY_COUNT])) {
            fail(header, ERR_STALE);
            return false;
        }
        int known = state.objects[slot * OBJECT_WORDS + F_DEFINITION];
        if ((definition > 0 && known > 0 && known != definition) ||
            (!observer && definition < 0 && known < 0)) {
            fail(header, ERR_COMMAND);
            return false;
        }
    }
    if (!preflight_look_window(state, look, index, slot)) {
        return false;
    }
    if (slot && definition > 0 &&
        required_subscriptions(*state.actions, slot, definition) >
            SUBSCRIPTIONS - header[H_SUBSCRIPTION_COUNT]) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    card[LC_SLOT] = slot;
    card[LC_INCARNATION] = input[LOBS_INCARNATION];
    card[LC_DEFINITION] = definition;
    card[LC_CREATURE] = creature;
    card[LC_PUBLIC_DISCLOSURE] = public_fact;
    if (slot && !public_fact) {
        if (definition > 0) {
            state.objects[slot * OBJECT_WORDS + F_DEFINITION] = definition;
            state.objects[slot * OBJECT_WORDS + F_CREATURE] = creature;
        }
        state.actions->turn_objects[slot * TURN_OBJECT_WORDS + TO_LIBRARY_RANK] = index;
        clear_library_interval(state.actions->turn_objects + slot * TURN_OBJECT_WORDS);
        bind_source_abilities(*state.actions, slot);
    }
    look[LS_READY] |= 1 << index;
    ++header[H_LOOK_OBSERVATION_INDEX];
    return true;
}

// Retain the old named one-card entry for the compilation boundary contract.
__device__ bool apply_look_observation(const EffectState &state, int *look) {
    return apply_look_observation_at(state, look, 0);
}

__device__ void complete_look(const EffectState &state, int *look) {
    int player = look[LS_PLAYER], kind = look[LS_KIND];
    int *history = state.actions->look_history;
    history[player] = (history[player] < 0 ? 0 : history[player]) | kind;
    state.actions->look_known[player] |= kind;
    turn_event(state.header, state.events, kind == LOOK_SURVEIL ? EV_SURVEILLED : EV_SCRIED,
        effect_frame(state)[FR_SOURCE], effect_frame(state)[FR_INCARNATION], player, -1);
    state.events[(state.header[H_EVENT_COUNT] - 1) * EVENT_WORDS + E_AMOUNT] = look[LS_AMOUNT];
    trace(state.header, state.logs, T_LOOK, effect_frame(state)[FR_SOURCE],
        effect_frame(state)[FR_INCARNATION], look[LS_INSTANCE], kind, look[LS_AMOUNT],
        state.header[H_BOUNDARY_GROUP], state.tracing);
    look[LS_ACTIVE] = 0;
    ++state.header[H_PC];
    if (state.header[H_MODE] != M_ERROR) {
        state.header[H_MODE] = M_MATCH;
    }
}

__device__ void effect_look_one(const EffectState &state, int kind, int amount) {
    int *header = state.header, *look = state.actions->look_state;
    const int *frame = effect_frame(state);
    if (frame[FR_CONTROLLER] < 0 || frame[FR_CONTROLLER] >= PLAYER_COUNT ||
        (kind != LOOK_SURVEIL && kind != LOOK_SCRY) || amount < 0 || amount > 2 ||
        (kind == LOOK_SCRY && amount > 1)) {
        fail(header, ERR_UNSUPPORTED);
        return;
    }
    if (!amount) {
        ++header[H_PC];
        return;
    }
    if (!require_single_library_bank(header, frame[FR_CONTROLLER])) {
        return;
    }
    if (!look[LS_ACTIVE]) {
        LibraryView library;
        if (!inspect_library(header, state.objects, state.actions->turn_objects, state.slots,
                frame[FR_CONTROLLER], library)) {
            return;
        }
        for (int word = 0; word < LOOK_STATE_WORDS; ++word) {
            look[word] = 0;
        }
        look[LS_ACTIVE] = 1;
        look[LS_INSTANCE] = frame[FR_INSTANCE];
        look[LS_PLAYER] = frame[FR_CONTROLLER];
        look[LS_KIND] = kind;
        look[LS_LIBRARY_COUNT] = library.count;
        look[LS_AMOUNT] = amount < library.count ? amount : library.count;
        for (int index = 0; index < look[LS_AMOUNT]; ++index) {
            int *card = look_card(look, index);
            card[LC_DEFINITION] = card[LC_CREATURE] = -1;
            for (int slot = 1; slot < state.slots; ++slot) {
                const int *object = state.objects + slot * OBJECT_WORDS;
                if (object[F_ZONE] == Z_LIBRARY && object[F_OWNER] == look[LS_PLAYER] &&
                    state.actions->turn_objects[slot * TURN_OBJECT_WORDS + TO_LIBRARY_RANK] ==
                        index) {
                    card[LC_SLOT] = slot;
                    card[LC_INCARNATION] = object[F_INCARNATION];
                    card[LC_DEFINITION] = object[F_DEFINITION];
                    card[LC_CREATURE] = object[F_CREATURE];
                    if (card[LC_DEFINITION] > 0 && card[LC_CREATURE] >= 0) {
                        look[LS_READY] |= 1 << index;
                    }
                }
            }
        }
        if (!library.count) {
            begin_turn_events(header, CONT_RESOLVE_EFFECT);
            complete_look(state, look);
            return;
        }
    }
    if (look[LS_INSTANCE] != frame[FR_INSTANCE] || look[LS_KIND] != kind) {
        fail(header, ERR_PROGRAM);
        return;
    }
    // All current top cards are exposed before the single grouped choice.
    for (int index = 0; index < look[LS_AMOUNT]; ++index) {
        int *card = look_card(look, index);
        bool needs_fact = !card[LC_SLOT] || card[LC_DEFINITION] < 0;
        if (!(look[LS_READY] & (1 << index)) && needs_fact) {
            if (!apply_look_observation_at(state, look, index)) {
                if (header[H_MODE] != M_ERROR) {
                    header[H_MODE] = M_LOOK_OBSERVATION;
                }
                return;
            }
        }
    }
    header[H_MODE] = M_LOOK_CHOICE;
}

__device__ bool preflight_look_choice(const EffectState &state, const int *command) {
    if (!require_single_library_bank(state.header, state.actions->look_state[LS_PLAYER])) {
        return false;
    }
    int *header = state.header, *look = state.actions->look_state;
    int choice = command[LOOK_CMD_CHOICE], player = look[LS_PLAYER];
    int amount = look[LS_AMOUNT];
    bool grouped = amount == 2 && look[LS_KIND] == LOOK_SURVEIL;
    int reverse = grouped ? command[LOOK_CMD_RETAINED_ORDER] : 0;
    if ((look[LS_KIND] != LOOK_SCRY && look[LS_KIND] != LOOK_SURVEIL) ||
        command[C_KIND] != CMD_LOOK_CHOICE || command[LOOK_CMD_PLAYER] != player ||
        !look[LS_ACTIVE] || look[LS_INSTANCE] != effect_frame(state)[FR_INSTANCE] ||
        (grouped ? (choice < 0 || choice > 3 || reverse < 0 || reverse > 1)
                 : (choice != LOOK_CHOICE_KEEP &&
                       choice != (look[LS_KIND] == LOOK_SURVEIL ? LOOK_CHOICE_GRAVEYARD
                                                                : LOOK_CHOICE_BOTTOM)))) {
        fail(header, ERR_COMMAND);
        return false;
    }
    if (!preflight_look_window(state, look, -1, 0)) {
        return false;
    }
    if (look[LS_KIND] == LOOK_SCRY && choice == LOOK_CHOICE_BOTTOM && !look[LS_TOP]) {
        for (int slot = 1; slot < state.slots; ++slot) {
            if (state.objects[slot * OBJECT_WORDS + F_ZONE] == Z_LIBRARY &&
                state.objects[slot * OBJECT_WORDS + F_OWNER] == player &&
                state.actions->turn_objects[slot * TURN_OBJECT_WORDS + TO_LIBRARY_LOWER_PLUS_ONE]) {
                // Anonymous rotation of correlated segments is not represented.
                // Refuse before events/ranks/history change; never pick a top.
                fail(header, ERR_UNSUPPORTED);
                return false;
            }
        }
    }
    int required = 0;
    int graveyard_slots[2], graveyard_count = 0;
    for (int index = 0; index < amount; ++index) {
        int *card = look_card(look, index);
        bool graveyard = look[LS_KIND] == LOOK_SURVEIL && (choice & (1 << index));
        if (graveyard && card[LC_SLOT]) {
            graveyard_slots[graveyard_count++] = card[LC_SLOT];
        }
        if (card[LC_PUBLIC_DISCLOSURE] && !graveyard) {
            fail(header, ERR_COMMAND);
            return false;
        }
        if (graveyard && (!card[LC_SLOT] || card[LC_DEFINITION] < 0 || card[LC_CREATURE] < 0)) {
            look[LS_READY] &= ~(1 << index);
            header[H_MODE] = M_LOOK_OBSERVATION;
            return false;
        }
        if (card[LC_SLOT] && !source_in_zone(state.objects, card[LC_SLOT], card[LC_INCARNATION],
                                 state.slots, Z_LIBRARY)) {
            fail(header, ERR_STALE);
            return false;
        }
        if (graveyard &&
            (!validate_zone_movement(header, state.objects + card[LC_SLOT] * OBJECT_WORDS,
                 Z_GRAVEYARD, state.actions->source_info) ||
                card[LC_INCARNATION] == 2147483647)) {
            if (header[H_MODE] != M_ERROR) {
                fail(header, ERR_CAPACITY);
            }
            return false;
        }
        if (card[LC_SLOT]) {
            int definition = card[LC_DEFINITION] > 0
                                 ? card[LC_DEFINITION]
                                 : state.objects[card[LC_SLOT] * OBJECT_WORDS + F_DEFINITION];
            required += required_subscriptions(*state.actions, card[LC_SLOT], definition);
        }
    }
    if (required > SUBSCRIPTIONS - header[H_SUBSCRIPTION_COUNT]) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    if (!preflight_library_graveyard_history(
            *state.actions, graveyard_slots, graveyard_count, Z_GRAVEYARD)) {
        return false;
    }
    return true;
}

// Query the very same preflight, using private header/look copies. All remaining
// views are borrowed read-only before the commit's first event/movement.
__device__ bool query_look_choice(
    const ActionState &state, const int *command, int &error, int &mode) {
    int header[HEADER_WORDS], look[LOOK_STATE_WORDS];
    for (int word = 0; word < HEADER_WORDS; ++word) {
        header[word] = state.header[word];
    }
    for (int word = 0; word < LOOK_STATE_WORDS; ++word) {
        look[word] = state.look_state[word];
    }
    if (header[H_MODE] != M_LOOK_CHOICE || !header[H_STACK_COUNT]) {
        error = ERR_COMMAND;
        mode = header[H_MODE];
        return false;
    }
    SourceInfoState info = *state.source_info;
    info.header = header;
    ActionState borrowed = state;
    borrowed.header = header;
    borrowed.look_state = look;
    borrowed.source_info = &info;
    EffectState effect = {header, state.objects, nullptr, state.stack, nullptr, state.stats,
        state.effects, nullptr, state.slots, nullptr, false, &borrowed, nullptr};
    bool result = preflight_look_choice(effect, command);
    error = header[H_ERROR];
    mode = header[H_MODE];
    return result;
}

__device__ bool apply_look_choice(const EffectState &state, const int *command) {
    if (!preflight_look_choice(state, command)) {
        return false;
    }
    int *header = state.header, *look = state.actions->look_state;
    int choice = command[LOOK_CMD_CHOICE], player = look[LS_PLAYER];
    int amount = look[LS_AMOUNT];
    bool grouped = amount == 2 && look[LS_KIND] == LOOK_SURVEIL;
    int reverse = grouped ? command[LOOK_CMD_RETAINED_ORDER] : 0;
    begin_turn_events(header, CONT_RESOLVE_EFFECT);
    // Remove selected cards in original top order. Rank decrements are atomic
    // with the grouped action; neither triggers nor a second look can intervene.
    int removed = 0;
    for (int index = 0; index < amount; ++index) {
        int *card = look_card(look, index);
        bool graveyard = look[LS_KIND] == LOOK_SURVEIL && (choice & (1 << index));
        if (graveyard) {
            int slot = card[LC_SLOT];
            move_object(header, state.objects, state.events, slot, Z_GRAVEYARD,
                header[H_BOUNDARY_GROUP], state.logs, state.tracing, state.actions->source_info);
            int *event = state.events + (header[H_EVENT_COUNT] - 1) * EVENT_WORDS;
            if (card[LC_DEFINITION] > 0) {
                int *object = state.objects + slot * OBJECT_WORDS;
                object[F_DEFINITION] = object[F_PRINTED_DEFINITION] = card[LC_DEFINITION];
                object[F_CREATURE] = object[F_PRINTED_CREATURE] = card[LC_CREATURE];
                event[E_CREATURE] = card[LC_CREATURE];
            }
            event[E_TURN_STEP] = header[H_TURN_STEP];
            event[E_TURN] = header[H_TURN];
            // The second selected card need not have been at rank zero.
            int rank = index - removed;
            remove_known_library_position(
                state.objects, state.actions->turn_objects, state.slots, player, slot, rank);
            ++removed;
            // Retain only actual graveyard arrivals and their new incarnation.
            // A replacement destination never qualifies as put there this way.
            if (state.objects[slot * OBJECT_WORDS + F_ZONE] == Z_GRAVEYARD) {
                look[LS_GRAVEYARD_MASK] |= 1 << index;
                card[LC_INCARNATION] = state.objects[slot * OBJECT_WORDS + F_INCARNATION];
            }
            bind_source_abilities(*state.actions, slot);
        }
    }
    if (look[LS_KIND] == LOOK_SCRY && choice == LOOK_CHOICE_BOTTOM) {
        int top = look[LS_TOP];
        remove_library_top(state.objects, state.actions->turn_objects, state.slots, player, top);
        if (top) {
            state.actions->turn_objects[top * TURN_OBJECT_WORDS + TO_LIBRARY_RANK] =
                look[LS_LIBRARY_COUNT] - 1;
        }
    } else if (grouped && choice == 0 && reverse) {
        for (int index = 0; index < 2; ++index) {
            int slot = look_card(look, index)[LC_SLOT];
            if (slot) {
                state.actions->turn_objects[slot * TURN_OBJECT_WORDS + TO_LIBRARY_RANK] = 1 - index;
            }
        }
    }
    trace(header, state.logs, T_LOOK_CHOICE, effect_frame(state)[FR_SOURCE],
        effect_frame(state)[FR_INCARNATION], look[LS_INSTANCE], choice, look[LS_TOP],
        header[H_BOUNDARY_GROUP], state.tracing);
    complete_look(state, look);
    if (header[H_MODE] != M_ERROR) {
        ++header[H_COMMAND];
    }
    return header[H_MODE] != M_ERROR;
}

// A resolution continuation over the cards actually surveilled into graveyard.
// The retained new lifetimes, not arbitrary graveyard membership, bind the result.
__device__ bool return_surveilled_cards(
    const EffectState &state, int excluded_types, int amount_kind) {
    int *look = state.actions->look_state;
    const int *frame = effect_frame(state);
    if (look[LS_ACTIVE] || look[LS_INSTANCE] != frame[FR_INSTANCE] ||
        look[LS_KIND] != LOOK_SURVEIL || look[LS_PLAYER] != frame[FR_CONTROLLER] ||
        (amount_kind ? excluded_types != 0 : excluded_types <= 0)) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    int selected = 0;
    for (int index = 0; index < look[LS_AMOUNT]; ++index) {
        const int *card = look_card(look, index);
        if (!(look[LS_GRAVEYARD_MASK] & (1 << index)) ||
            !source_in_zone(
                state.objects, card[LC_SLOT], card[LC_INCARNATION], state.slots, Z_GRAVEYARD)) {
            continue;
        }
        const int *object = state.objects + card[LC_SLOT] * OBJECT_WORDS;
        const PublicCardTypesView definitions = {
            state.actions->definitions, state.actions->definition_count, state.actions->colors};
        if (amount_kind) {
            int amount;
            bool known;
            if (!read_effect_amount(
                    state.header, amount_kind, frame[FR_CONTROLLER], amount, known)) {
                return false;
            }
            int value = graveyard_card_mana_value(
                object, state.stats + card[LC_SLOT] * STAT_WORDS, definitions);
            if (value < 0 || (value > amount && !known)) {
                fail(state.header, ERR_UNKNOWN);
                return false;
            }
            if (value > amount) {
                continue;
            }
        } else {
            int types = current_public_card_types(
                object, state.stats + card[LC_SLOT] * STAT_WORDS, definitions);
            if (types < 0) {
                fail(state.header, ERR_UNKNOWN);
                return false;
            }
            if (types & excluded_types) {
                continue;
            }
        }
        if (object[F_INCARNATION] == 2147483647 ||
            !validate_zone_movement(state.header, object, Z_HAND, state.actions->source_info)) {
            if (state.header[H_MODE] != M_ERROR) {
                fail(state.header, ERR_CAPACITY);
            }
            return false;
        }
        selected |= 1 << index;
    }
    if (!selected) {
        return true;
    }
    int trace_rows = 0;
    for (int index = 0; index < look[LS_AMOUNT]; ++index) {
        trace_rows += (selected >> index) & 1;
    }
    if (state.tracing && trace_rows > TRACES - state.header[H_TRACE_COUNT]) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    begin_turn_events(state.header, CONT_RESOLVE_EFFECT);
    for (int index = 0; index < look[LS_AMOUNT]; ++index) {
        if (selected & (1 << index)) {
            move_object(state.header, state.objects, state.events, look_card(look, index)[LC_SLOT],
                Z_HAND, state.header[H_BOUNDARY_GROUP], state.logs, state.tracing,
                state.actions->source_info);
        }
    }
    return state.header[H_MODE] != M_ERROR;
}

__device__ bool effect_return_surveilled_cards(const EffectState &state, int excluded_types) {
    return return_surveilled_cards(state, excluded_types, 0);
}

__device__ bool effect_return_surveilled_mana_value(const EffectState &state, int amount_kind) {
    return return_surveilled_cards(state, 0, amount_kind);
}
