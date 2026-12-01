// Outside storage is not an in-game Magic zone. Source format legality is a
// lifetime-bound fact, separate from ownership and public name knowledge.
__device__ int outside_card_name(const ActionState &state, int slot) {
    int definition = state.objects[slot * OBJECT_WORDS + F_DEFINITION];
    const int *face = card_definition(state, definition);
    if (face && face[CARD_NAME_KEY] > 0) {
        return face[CARD_NAME_KEY];
    }
    for (int index = 0; index < state.search_definition_count; ++index) {
        const int *row = state.search_definitions + index * SEARCH_DEFINITION_WORDS;
        if (row[SEARCH_DEF_DEFINITION] == definition) {
            return row[SEARCH_DEF_NAME_KEY] > 0 ? row[SEARCH_DEF_NAME_KEY] : -1;
        }
    }
    return -1;
}

__device__ int outside_card_member(const ActionState &state, int slot, int player) {
    if (slot <= 0 || slot >= state.slots) {
        return 0;
    }
    const int *obj = state.objects + slot * OBJECT_WORDS;
    if ((obj[F_ZONE] != Z_SIDEBOARD && obj[F_ZONE] != Z_OUTSIDE) ||
        (obj[F_OWNER] >= 0 && obj[F_OWNER] != player) || obj[F_TOKEN] == 1 ||
        obj[F_SPELL_COPY] > 0) {
        return 0;
    }
    int format = state.header[H_OUTSIDE_FORMAT];
    if (format == OUTSIDE_FORMAT_SANCTIONED_SIDEBOARD && obj[F_ZONE] != Z_SIDEBOARD) {
        return 0;
    }
    if (format != OUTSIDE_FORMAT_SANCTIONED_SIDEBOARD && format != OUTSIDE_FORMAT_CASUAL_OUTSIDE) {
        return -1;
    }
    int fact = state.turn_objects[slot * TURN_OBJECT_WORDS + TO_OUTSIDE_ELIGIBILITY_LIFETIME];
    if (fact == -obj[F_INCARNATION]) {
        return 0;
    }
    if (fact != obj[F_INCARNATION] || obj[F_INCARNATION] <= 0 || obj[F_OWNER] < 0 ||
        obj[F_TOKEN] < 0 || obj[F_SPELL_COPY] < 0 || obj[F_DEFINITION] <= 0 ||
        obj[F_PRINTED_DEFINITION] != obj[F_DEFINITION] || obj[F_CREATURE] < 0 ||
        obj[F_PRINTED_CREATURE] != obj[F_CREATURE] || outside_card_name(state, slot) <= 0) {
        return -1;
    }
    return 1;
}

// 1 proves a legal pair exists; 0 proves insufficient; -1 remains unknown.
// Known legal alternatives need not establish an exhaustive private pool.
__device__ int outside_pair_available(const ActionState &state, int player) {
    int first_name = 0;
    bool unknown = !(state.header[H_OUTSIDE_COMPLETE] & (1 << player));
    for (int slot = 1; slot < state.slots; ++slot) {
        int member = outside_card_member(state, slot, player);
        unknown |= member < 0;
        if (member == 1) {
            int name = outside_card_name(state, slot);
            if (first_name && first_name != name) {
                return 1;
            }
            first_name = name;
        }
    }
    return unknown ? -1 : 0;
}

__device__ bool effect_may_reveal_outside_distinct_pair(const EffectState &state) {
    int *header = state.header;
    const int *frame = effect_frame(state);
    if (!header[H_CHOICE_KIND]) {
        if (!begin_resolution_choice(*state.actions, CHOICE_KIND_OUTSIDE_MAY, frame[FR_CONTROLLER],
                frame[FR_INSTANCE], frame[FR_SOURCE], frame[FR_INCARNATION])) {
            return false;
        }
        // This envelope explicitly owns FILTER as tri-state pair availability.
        header[H_CHOICE_FILTER] = outside_pair_available(*state.actions, frame[FR_CONTROLLER]);
        return false;
    }
    if (header[H_CHOICE_KIND] != CHOICE_KIND_OUTSIDE_MAY ||
        header[H_CHOICE_FRAME] != frame[FR_INSTANCE] ||
        header[H_CHOICE_PLAYER] != frame[FR_CONTROLLER] || header[H_CHOICE_ANSWER] < 0 ||
        header[H_CHOICE_ANSWER] > 1) {
        fail(header, ERR_STALE);
        return false;
    }
    header[H_VALUE] = header[H_CHOICE_ANSWER];
    finish_resolution_choice(header);
    return true;
}

// A public pair is an event-time input, not a private pool or policy action.
// Validate the complete envelope before enriching either physical identity.
__device__ bool observe_public_outside_pair(const ActionState &state, const int *observations) {
    int *header = state.header;
    int index = header[H_ACTION_OBSERVATION_INDEX];
    if (index >= header[H_ACTION_OBSERVATION_COUNT]) {
        return true;
    }
    const int *context = observations + index * ACTION_OBSERVATION_WORDS;
    if (context[ACTION_OBS_KIND] != ACTION_OBSERVATION_KIND_PUBLIC_OUTSIDE_CONTEXT) {
        return true;
    }
    if (index + 3 > header[H_ACTION_OBSERVATION_COUNT] || header[H_MODE] != M_OBJECT_CHOICE ||
        header[H_CHOICE_KIND] != CHOICE_KIND_OUTSIDE_MAY || header[H_STACK_COUNT] <= 0 ||
        header[H_VIEWER] < 0 || header[H_VIEWER] >= PLAYER_COUNT ||
        header[H_VIEWER] == header[H_CHOICE_PLAYER] ||
        header[H_OUTSIDE_FORMAT] != OUTSIDE_FORMAT_SANCTIONED_SIDEBOARD) {
        fail(header, ERR_COMMAND);
        return false;
    }
    const int *frame = state.stack + (header[H_STACK_COUNT] - 1) * FRAME_WORDS;
    int source = frame[FR_SOURCE], player = frame[FR_CONTROLLER];
    if (context[OUTSIDE_PAIR_OBS_FRAME] != header[H_CHOICE_FRAME] ||
        context[OUTSIDE_PAIR_OBS_REQUEST] != header[H_CHOICE_REQUEST] ||
        context[OUTSIDE_PAIR_OBS_SOURCE] != source ||
        frame[FR_INSTANCE] != header[H_CHOICE_FRAME] || player != header[H_CHOICE_PLAYER] ||
        source <= 0 || source >= state.slots ||
        frame[FR_INCARNATION] != state.objects[source * OBJECT_WORDS + F_INCARNATION] ||
        state.objects[source * OBJECT_WORDS + F_ZONE] != Z_STACK ||
        state.objects[source * OBJECT_WORDS + F_CONTROLLER] != player ||
        header[H_CHOICE_SUBJECT] != source ||
        header[H_CHOICE_SUBJECT_INCARNATION] != frame[FR_INCARNATION] ||
        state.programs[header[H_PC] * PROGRAM_WORDS + P_OPCODE] !=
            OP_MAY_REVEAL_OUTSIDE_DISTINCT_PAIR) {
        fail(header, ERR_STALE);
        return false;
    }
    int slots[2], definitions[2], creatures[2], names[2];
    for (int member = 0; member < 2; ++member) {
        const int *input = context + (member + 1) * ACTION_OBSERVATION_WORDS;
        int slot = input[ACTION_OBS_SLOT], incarnation = input[ACTION_OBS_INCARNATION];
        int definition = input[ACTION_OBS_DEFINITION];
        if (input[ACTION_OBS_KIND] != ACTION_OBSERVATION_KIND_PUBLIC_OUTSIDE_CARD || slot <= 0 ||
            slot >= state.slots || incarnation <= 0 || definition <= 0) {
            fail(header, ERR_COMMAND);
            return false;
        }
        const int *object = state.objects + slot * OBJECT_WORDS;
        const int *card = card_definition(state, definition);
        if (!card || card[CARD_NAME_KEY] <= 0) {
            fail(header, ERR_UNSUPPORTED);
            return false;
        }
        int creature = !!(card[CARD_TYPES] & TYPE_CREATURE);
        if (object[F_OWNER] != player || object[F_CONTROLLER] != player ||
            object[F_ZONE] != Z_SIDEBOARD || object[F_INCARNATION] != incarnation ||
            object[F_TOKEN] != 0 || object[F_SPELL_COPY] != 0 ||
            state.turn_objects[slot * TURN_OBJECT_WORDS + TO_OUTSIDE_ELIGIBILITY_LIFETIME] !=
                incarnation ||
            (object[F_DEFINITION] != -1 && object[F_DEFINITION] != definition) ||
            (object[F_PRINTED_DEFINITION] != -1 && object[F_PRINTED_DEFINITION] != definition) ||
            (object[F_CREATURE] != -1 && object[F_CREATURE] != creature) ||
            (object[F_PRINTED_CREATURE] != -1 && object[F_PRINTED_CREATURE] != creature)) {
            fail(header, ERR_STALE);
            return false;
        }
        slots[member] = slot;
        definitions[member] = definition;
        creatures[member] = creature;
        names[member] = card[CARD_NAME_KEY];
    }
    if (slots[0] == slots[1] || names[0] == names[1]) {
        fail(header, ERR_COMMAND);
        return false;
    }
    for (int member = 0; member < 2; ++member) {
        int *object = state.objects + slots[member] * OBJECT_WORDS;
        object[F_DEFINITION] = definitions[member];
        object[F_PRINTED_DEFINITION] = definitions[member];
        object[F_CREATURE] = creatures[member];
        object[F_PRINTED_CREATURE] = creatures[member];
    }
    header[H_ACTION_OBSERVATION_INDEX] += 3;
    header[H_CHOICE_FILTER] = outside_pair_available(state, player);
    return true;
}

__device__ void apply_outside_optional(
    const ActionState &state, const int *command, const int *observations) {
    int *header = state.header;
    int value = command[RESOLUTION_CHOICE_CMD_VALUE];
    if (header[H_CHOICE_KIND] != CHOICE_KIND_OUTSIDE_MAY ||
        command[C_KIND] != CMD_CHOOSE_RESOLUTION ||
        !resolution_choice_identity(
            state, command[RESOLUTION_CHOICE_CMD_PLAYER], command[RESOLUTION_CHOICE_CMD_REQUEST]) ||
        value < 0 || value > 1) {
        fail(header, ERR_COMMAND);
        return;
    }
    if (value) {
        if (!observe_public_outside_pair(state, observations)) {
            return;
        }
        int available = outside_pair_available(state, header[H_CHOICE_PLAYER]);
        if (available != 1 || header[H_CHOICE_FILTER] != 1) {
            fail(header, available < 0 ? ERR_UNKNOWN : ERR_COMMAND);
            return;
        }
    }
    header[H_CHOICE_ANSWER] = value;
    ++header[H_COMMAND];
    header[H_MODE] = M_RESOLVE;
}

enum OutsidePairReceiptField {
    OUTSIDE_PAIR_FIRST_SLOT = FX_TARGET,
    OUTSIDE_PAIR_FIRST_LIFETIME = FX_INCARNATION,
    OUTSIDE_PAIR_SECOND_SLOT = FX_TOUGHNESS,
    OUTSIDE_PAIR_SECOND_LIFETIME = FX_KEYWORDS,
    OUTSIDE_PAIR_OWNER_FRAME = FX_POWER
};

// One inert row owns exactly the two publicly revealed physical lifetimes.
// target/incarnation = first; toughness/keywords = second; power = owner frame.
__device__ int *outside_pair_receipt(const EffectState &state) {
    int instance = effect_frame(state)[FR_INSTANCE];
    for (int index = 0; index < EFFECTS; ++index) {
        int *row = state.effects + index * EFFECT_WORDS;
        if (row[FX_ACTIVE] && row[FX_KIND] == FX_KIND_OUTSIDE_REVEALED_PAIR &&
            row[FX_POWER] == instance) {
            return row;
        }
    }
    return nullptr;
}

__device__ bool effect_reveal_outside_distinct_pair(const EffectState &state) {
    const ActionState &actions = *state.actions;
    int *header = state.header;
    const int *frame = effect_frame(state);
    int player = frame[FR_CONTROLLER];
    if (!header[H_CHOICE_KIND]) {
        int first_name = 0;
        bool distinct = false, unknown = !(header[H_OUTSIDE_COMPLETE] & (1 << player));
        for (int slot = 1; slot < state.slots; ++slot) {
            int member = outside_card_member(actions, slot, player);
            unknown |= member < 0;
            actions.choice_options[slot] =
                member == 1 ? state.objects[slot * OBJECT_WORDS + F_INCARNATION] : 0;
            if (member == 1) {
                int name = outside_card_name(actions, slot);
                distinct |= first_name && first_name != name;
                first_name = name;
            }
        }
        if (!distinct) {
            if (unknown) {
                fail(header, ERR_UNKNOWN);
                return false;
            }
            return true;
        }
        if (!begin_resolution_choice(
                actions, CHOICE_KIND_OUTSIDE_PAIR, player, frame[FR_INSTANCE])) {
            return false;
        }
        header[H_CHOICE_SLOT] = header[H_CHOICE_INCARNATION] = 0;
        return false;
    }
    int first = header[H_CHOICE_SUBJECT], second = header[H_CHOICE_SLOT];
    if (header[H_CHOICE_KIND] != CHOICE_KIND_OUTSIDE_PAIR ||
        header[H_CHOICE_FRAME] != frame[FR_INSTANCE] || header[H_CHOICE_PLAYER] != player ||
        first == second || outside_card_member(actions, first, player) != 1 ||
        outside_card_member(actions, second, player) != 1 ||
        state.objects[first * OBJECT_WORDS + F_INCARNATION] !=
            header[H_CHOICE_SUBJECT_INCARNATION] ||
        state.objects[second * OBJECT_WORDS + F_INCARNATION] != header[H_CHOICE_INCARNATION] ||
        outside_card_name(actions, first) == outside_card_name(actions, second)) {
        fail(header, ERR_STALE);
        return false;
    }
    int *receipt = nullptr;
    for (int index = 0; index < EFFECTS; ++index) {
        if (!state.effects[index * EFFECT_WORDS + FX_ACTIVE]) {
            receipt = state.effects + index * EFFECT_WORDS;
            break;
        }
    }
    if (!receipt || outside_pair_receipt(state) || header[H_BOUNDARY_GROUP] == 2147483647 ||
        (state.tracing && header[H_TRACE_COUNT] > TRACES - 2)) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    for (int word = 0; word < EFFECT_WORDS; ++word) {
        receipt[word] = 0;
    }
    receipt[FX_ACTIVE] = 1;
    receipt[FX_KIND] = FX_KIND_OUTSIDE_REVEALED_PAIR;
    receipt[OUTSIDE_PAIR_FIRST_SLOT] = first;
    receipt[OUTSIDE_PAIR_FIRST_LIFETIME] = header[H_CHOICE_SUBJECT_INCARNATION];
    receipt[OUTSIDE_PAIR_SECOND_SLOT] = second;
    receipt[OUTSIDE_PAIR_SECOND_LIFETIME] = header[H_CHOICE_INCARNATION];
    receipt[OUTSIDE_PAIR_OWNER_FRAME] = frame[FR_INSTANCE];
    finish_resolution_choice(header);
    header[H_CHOICE_SLOT] = header[H_CHOICE_INCARNATION] = 0;
    ++header[H_BOUNDARY_GROUP];
    begin_turn_events(header, CONT_RESOLVE_EFFECT);
    for (int index = 0; index < 2; ++index) {
        int slot = index ? second : first;
        const int *object = state.objects + slot * OBJECT_WORDS;
        int incarnation = object[F_INCARNATION];
        actions.turn_objects[slot * TURN_OBJECT_WORDS + TO_CARD_PUBLIC_LIFETIME] = incarnation;
        turn_event(
            header, state.events, EV_CARD_REVEALED, slot, incarnation, player, object[F_CREATURE]);
        trace(header, state.logs, T_REVEAL, slot, incarnation, frame[FR_INSTANCE], player,
            object[F_DEFINITION], header[H_BOUNDARY_GROUP], state.tracing);
    }
    header[H_MODE] = M_MATCH;
    return true;
}

__device__ void apply_outside_choice(const ActionState &state, const int *command) {
    int *header = state.header;
    int kind = header[H_CHOICE_KIND], slot = command[OBJECT_CHOICE_CMD_SLOT];
    if ((kind != CHOICE_KIND_OUTSIDE_PAIR && kind != CHOICE_KIND_OUTSIDE_PICK) ||
        command[C_KIND] != CMD_CHOOSE_OBJECT ||
        !resolution_choice_identity(
            state, command[OBJECT_CHOICE_CMD_PLAYER], command[OBJECT_CHOICE_CMD_REQUEST])) {
        fail(header, ERR_COMMAND);
        return;
    }
    if (slot <= 0 || slot >= state.slots || state.choice_options[slot] <= 0 ||
        command[OBJECT_CHOICE_CMD_INCARNATION] != state.choice_options[slot] ||
        state.objects[slot * OBJECT_WORDS + F_INCARNATION] != state.choice_options[slot]) {
        fail(header, ERR_STALE);
        return;
    }
    int controller = state.stack[(header[H_STACK_COUNT] - 1) * FRAME_WORDS + FR_CONTROLLER];
    if (outside_card_member(state, slot, controller) != 1) {
        fail(header, ERR_STALE);
        return;
    }
    if (kind == CHOICE_KIND_OUTSIDE_PAIR) {
        int first = header[H_CHOICE_SUBJECT];
        if (first && (outside_card_member(state, first, controller) != 1 ||
                         state.objects[first * OBJECT_WORDS + F_INCARNATION] !=
                             header[H_CHOICE_SUBJECT_INCARNATION] ||
                         outside_card_name(state, first) == outside_card_name(state, slot))) {
            fail(header, ERR_COMMAND);
            return;
        }
        if (!first) {
            if (header[H_CHOICE_REQUEST] == 2147483647) {
                fail(header, ERR_CAPACITY);
                return;
            }
            header[H_CHOICE_SUBJECT] = slot;
            header[H_CHOICE_SUBJECT_INCARNATION] = command[OBJECT_CHOICE_CMD_INCARNATION];
            // A fresh request rejects replay of the first selection. The native
            // provider sees only eligible cards with a different canonical name.
            ++header[H_CHOICE_REQUEST];
            int name = outside_card_name(state, slot);
            for (int other = 1; other < state.slots; ++other) {
                if (state.choice_options[other] && outside_card_name(state, other) == name) {
                    state.choice_options[other] = 0;
                }
            }
            ++header[H_COMMAND];
            return;
        }
    } else if (state.turn_objects[slot * TURN_OBJECT_WORDS + TO_CARD_PUBLIC_LIFETIME] !=
               command[OBJECT_CHOICE_CMD_INCARNATION]) {
        fail(header, ERR_STALE);
        return;
    }
    header[H_CHOICE_SLOT] = slot;
    header[H_CHOICE_INCARNATION] = command[OBJECT_CHOICE_CMD_INCARNATION];
    ++header[H_COMMAND];
    header[H_MODE] = M_RESOLVE;
}

__device__ bool effect_opponent_choose_revealed_to_hand(const EffectState &state) {
    int *receipt = outside_pair_receipt(state);
    if (!receipt) {
        return true;
    }
    const ActionState &actions = *state.actions;
    int *header = state.header;
    const int *frame = effect_frame(state);
    int controller = frame[FR_CONTROLLER];
    int slots[2] = {receipt[OUTSIDE_PAIR_FIRST_SLOT], receipt[OUTSIDE_PAIR_SECOND_SLOT]};
    int lifetimes[2] = {
        receipt[OUTSIDE_PAIR_FIRST_LIFETIME], receipt[OUTSIDE_PAIR_SECOND_LIFETIME]};
    for (int index = 0; index < 2; ++index) {
        int slot = slots[index];
        if (outside_card_member(actions, slot, controller) != 1 ||
            state.objects[slot * OBJECT_WORDS + F_INCARNATION] != lifetimes[index] ||
            actions.turn_objects[slot * TURN_OBJECT_WORDS + TO_CARD_PUBLIC_LIFETIME] !=
                lifetimes[index]) {
            fail(header, ERR_STALE);
            return false;
        }
    }
    if (!header[H_CHOICE_KIND]) {
        if (!begin_resolution_choice(
                actions, CHOICE_KIND_OUTSIDE_PICK, 1 - controller, frame[FR_INSTANCE])) {
            return false;
        }
        for (int slot = 0; slot < state.slots; ++slot) {
            actions.choice_options[slot] = 0;
        }
        actions.choice_options[slots[0]] = lifetimes[0];
        actions.choice_options[slots[1]] = lifetimes[1];
        header[H_CHOICE_SLOT] = header[H_CHOICE_INCARNATION] = 0;
        return false;
    }
    int slot = header[H_CHOICE_SLOT];
    if (header[H_CHOICE_KIND] != CHOICE_KIND_OUTSIDE_PICK ||
        header[H_CHOICE_PLAYER] != 1 - controller || header[H_CHOICE_FRAME] != frame[FR_INSTANCE] ||
        (slot != slots[0] && slot != slots[1]) ||
        header[H_CHOICE_INCARNATION] != state.objects[slot * OBJECT_WORDS + F_INCARNATION]) {
        fail(header, ERR_STALE);
        return false;
    }
    const int *object = state.objects + slot * OBJECT_WORDS;
    if (object[F_INCARNATION] == 2147483647 || header[H_BOUNDARY_GROUP] == 2147483647 ||
        required_subscriptions(actions, slot, object[F_DEFINITION]) >
            SUBSCRIPTIONS - header[H_SUBSCRIPTION_COUNT] ||
        (state.tracing && header[H_TRACE_COUNT] >= TRACES)) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    if (!validate_zone_movement(header, object, Z_HAND, actions.source_info) ||
        !preflight_source_fact_space(
            *actions.source_info, required_departure_facts(*actions.source_info, slot))) {
        return false;
    }
    finish_resolution_choice(header);
    header[H_CHOICE_SLOT] = header[H_CHOICE_INCARNATION] = 0;
    ++header[H_BOUNDARY_GROUP];
    begin_turn_events(header, CONT_RESOLVE_EFFECT);
    move_object(header, state.objects, state.events, slot, Z_HAND, header[H_BOUNDARY_GROUP],
        state.logs, state.tracing, actions.source_info);
    if (header[H_MODE] == M_ERROR) {
        return false;
    }
    // Outside cards acquire listeners only on genuine admission. Bind after
    // movement so hand abilities use the new lifetime before event matching.
    bind_source_abilities(actions, slot);
    actions.turn_objects[slot * TURN_OBJECT_WORDS + TO_CARD_PUBLIC_LIFETIME] =
        state.objects[slot * OBJECT_WORDS + F_INCARNATION];
    receipt[FX_ACTIVE] = 0;
    header[H_MODE] = M_MATCH;
    return true;
}
