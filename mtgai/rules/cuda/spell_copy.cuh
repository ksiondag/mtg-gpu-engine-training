// CR603.7a/e: creation freezes this controller and source lifetime. The listener
// is independent of a permanent's later zone, controller or ability changes.
// Existing subscription capacity is shared; disabled/expired delayed rows recycle.
__device__ bool effect_register_next_spell_copy(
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
        if (row[SUB_SOURCE_BINDING] == BIND_DELAYED_NEXT_SPELL &&
            (!row[SUB_ENABLED] || row[SUB_HISTORY_TURN] != header[H_TURN])) {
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
    row[SUB_SOURCE_BINDING] = BIND_DELAYED_NEXT_SPELL;
    row[SUB_SOURCE] = frame[FR_SOURCE];
    row[SUB_INCARNATION] = frame[FR_INCARNATION];
    row[SUB_CONTROLLER] = frame[FR_CONTROLLER];
    row[SUB_ABILITY] = ability;
    row[SUB_EVENT] = EV_SPELL_CAST;
    row[SUB_FROM_ZONE] = row[SUB_TO_ZONE] = row[SUB_CREATURE] = -1;
    row[SUB_PROGRAM] = program;
    row[SUB_HISTORY_TURN] = header[H_TURN];
    return true;
}

// Target changes are checked against the chosen candidate's lifetime and stack
// identity, not the original target binding. Unchanged targets bypass this path.
__device__ int legal_spell_copy_retarget(
    const ActionState &state, const int *copy, int role, int slot) {
    int view[FRAME_WORDS];
    target_role_frame(copy, role, view);
    if (slot > 0 && slot < state.slots) {
        view[FR_TARGET_INCARNATION] = state.objects[slot * OBJECT_WORDS + F_INCARNATION];
    } else {
        view[FR_TARGET_INCARNATION] = 0;
    }
    view[FR_RELATED_STACK_INSTANCE] = 0;
    return legal_target(view, state.objects, slot, state.slots, state.stats,
        {state.definitions, state.definition_count, state.colors},
        {state.header, state.stack, state.combat, state.turn_objects});
}

__device__ bool spell_copy_targets_distinct(const ActionState &state, const int *copy) {
    int definition = state.objects[copy[FR_SOURCE] * OBJECT_WORDS + F_DEFINITION];
    for (int index = 0; index < state.spell_mode_count; ++index) {
        const int *mode = state.spell_modes + index * SPELL_MODE_WORDS;
        if (mode[SPELL_MODE_DEFINITION] == definition &&
            mode[SPELL_MODE_SELECTION] == copy[FR_ABILITY]) {
            return mode[SPELL_MODE_TARGETS_DISTINCT];
        }
    }
    return false;
}

// The resolving ability remains the top frame. A provisional copy immediately
// below it retains copied decisions while target answers arrive, without priority.
// CHOICE_FILTER is the role cursor only for CHOICE_KIND_SPELL_COPY_TARGET.
__device__ int *resolving_spell_copy(const ActionState &state) {
    if (state.header[H_STACK_COUNT] < 2) {
        return nullptr;
    }
    int *copy = state.stack + (state.header[H_STACK_COUNT] - 2) * FRAME_WORDS;
    return copy[FR_VALID] && copy[FR_SPELL] && copy[FR_SOURCE] == state.header[H_CHOICE_SUBJECT] &&
                   copy[FR_INCARNATION] == state.header[H_CHOICE_SUBJECT_INCARNATION]
               ? copy
               : nullptr;
}

__device__ bool request_spell_copy_target(const ActionState &state, int *copy, int first_role) {
    for (int role = first_role; role < TARGET_ROLES; ++role) {
        int view[FRAME_WORDS];
        target_role_frame(copy, role, view);
        // CR707.10d: choosing new targets cannot change the number of targets.
        if (!view[FR_TARGET_FILTER] || no_target_selected(view)) {
            continue;
        }
        for (int slot = 0; slot < state.slots; ++slot) {
            state.choice_options[slot] = 0;
        }
        // Zero means keep this role, even when its existing target is illegal.
        bool final_role = true;
        for (int later = role + 1; later < TARGET_ROLES; ++later) {
            final_role &= !copy[target_role_word(copy, later, FR_TARGET_FILTER)] ||
                          copy[target_role_word(copy, later, FR_TARGET)] == TARGET_SELECTION_NONE;
        }
        int other = copy[role ? FR_TARGET : FR_SECONDARY_TARGET];
        bool distinct = spell_copy_targets_distinct(state, copy);
        state.choice_options[0] =
            !final_role || !distinct || view[FR_TARGET] != other ? TARGET_OPTION_NONE : 0;
        for (int candidate = 1; candidate < state.slots + PLAYER_COUNT; ++candidate) {
            int selection = candidate < state.slots
                                ? candidate
                                : TARGET_SELECTION_PLAYER0 - (candidate - state.slots);
            int legal = final_role && distinct && selection == other
                            ? 0
                            : legal_spell_copy_retarget(state, copy, role, selection);
            if (legal < 0) {
                fail(state.header, legal == -1 ? ERR_UNKNOWN : ERR_PROGRAM);
                return false;
            }
            if (candidate < state.slots) {
                state.choice_options[candidate] = legal;
            } else if (legal) {
                state.choice_options[0] |= TARGET_OPTION_PLAYER0 << (candidate - state.slots);
            }
        }
        for (int index = 0; index < state.header[H_STACK_COUNT]; ++index) {
            int *candidate = state.stack + index * FRAME_WORDS;
            candidate[FR_COPY_TARGET_ELIGIBLE] = 0;
            if (!candidate[FR_VALID] || candidate[FR_SPELL] ||
                (target_profile(view[FR_TARGET_FILTER]) !=
                        TARGET_FILTER_TRIGGERED_ABILITY_OR_COLORLESS_SPELL &&
                    target_profile(view[FR_TARGET_FILTER]) !=
                        TARGET_FILTER_ACTIVATED_OR_TRIGGERED_ABILITY)) {
                continue;
            }
            int selection = -3 - candidate[FR_INSTANCE];
            int legal = legal_spell_copy_retarget(state, copy, role, selection);
            if (legal < 0) {
                fail(state.header, ERR_UNKNOWN);
                return false;
            }
            candidate[FR_COPY_TARGET_ELIGIBLE] = legal;
        }
        const int *resolving = state.stack + (state.header[H_STACK_COUNT] - 1) * FRAME_WORDS;
        if (!begin_resolution_choice(state, CHOICE_KIND_SPELL_COPY_TARGET, copy[FR_CONTROLLER],
                resolving[FR_INSTANCE], copy[FR_SOURCE], copy[FR_INCARNATION])) {
            return false;
        }
        state.header[H_CHOICE_FILTER] = role;
        return false;
    }
    // Copies become targeting objects but do not generate a cast event or pay.
    begin_turn_events(state.header, CONT_RESOLVE_EFFECT);
    publish_targeting(state, copy);
    if (state.header[H_EVENT_COUNT]) {
        state.header[H_MODE] = M_MATCH;
    }
    return true;
}

__device__ void apply_spell_copy_target_answer(const ActionState &state, const int *command) {
    int *header = state.header;
    int *copy = resolving_spell_copy(state);
    int role = header[H_CHOICE_FILTER];
    int slot = command[OBJECT_CHOICE_CMD_SLOT];
    int incarnation = command[OBJECT_CHOICE_CMD_INCARNATION];
    if (!copy || role < 0 || role >= TARGET_ROLES || command[C_KIND] != CMD_CHOOSE_OBJECT ||
        !resolution_choice_identity(
            state, command[OBJECT_CHOICE_CMD_PLAYER], command[OBJECT_CHOICE_CMD_REQUEST])) {
        fail(header, ERR_COMMAND);
        return;
    }
    int view[FRAME_WORDS];
    target_role_frame(copy, role, view);
    if (!slot) {
        if (incarnation) {
            fail(header, ERR_COMMAND);
            return;
        }
    } else {
        int legal = legal_spell_copy_retarget(state, copy, role, slot);
        if (legal != 1 || !target_lifetime_matches(state.objects, slot, incarnation, state.slots)) {
            fail(header, legal < 0 ? ERR_UNKNOWN : ERR_COMMAND);
            return;
        }
    }
    int chosen = slot ? slot : view[FR_TARGET];
    bool later_role = false;
    for (int later = role + 1; later < TARGET_ROLES; ++later) {
        later_role |= copy[target_role_word(copy, later, FR_TARGET_FILTER)] &&
                      copy[target_role_word(copy, later, FR_TARGET)] != TARGET_SELECTION_NONE;
    }
    int other = copy[role ? FR_TARGET : FR_SECONDARY_TARGET];
    if (!later_role && spell_copy_targets_distinct(state, copy) &&
        chosen != TARGET_SELECTION_NONE && chosen == other) {
        fail(header, ERR_COMMAND);
        return;
    }
    if (slot) {
        copy[target_role_word(copy, role, FR_TARGET)] = slot;
        copy[target_role_word(copy, role, FR_TARGET_INCARNATION)] = incarnation;
        if (stack_spell_profile(view[FR_TARGET_FILTER])) {
            view[FR_TARGET] = slot;
            view[FR_TARGET_INCARNATION] = incarnation;
            view[FR_RELATED_STACK_INSTANCE] = 0;
            int index = target_spell_index(header, state.stack, view, slot, incarnation);
            copy[target_role_word(copy, role, FR_RELATED_STACK_INSTANCE)] =
                index >= 0 ? state.stack[index * FRAME_WORDS + FR_INSTANCE] : 0;
        }
    }
    for (int index = 0; index < state.slots; ++index) {
        state.choice_options[index] = 0;
    }
    header[H_CHOICE_FILTER] = role + 1;
    header[H_CHOICE_ANSWER] = 1;
    ++header[H_COMMAND];
    header[H_MODE] = M_RESOLVE;
}

// CR707.10/d: preserve modes and chosen targets; only replacement targets require
// current legality. Resolution choices are made independently by the copied spell.
__device__ bool finish_event_spell_copy(const EffectState &state, int repeated, bool completed) {
    if (!completed || !repeated) {
        return completed;
    }
    int *trigger = effect_frame(state);
    if (trigger[FR_REPLICATE_COUNT] <= 0) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    return --trigger[FR_REPLICATE_COUNT] == 0;
}

__device__ bool effect_copy_event_spell(const EffectState &state, int repeated) {
    const ActionState &actions = *state.actions;
    int *header = state.header;
    if (header[H_CHOICE_KIND] == CHOICE_KIND_SPELL_COPY_TARGET) {
        int *copy = resolving_spell_copy(actions);
        if (!copy || header[H_CHOICE_ANSWER] != 1) {
            fail(header, ERR_PROGRAM);
            return false;
        }
        int role = header[H_CHOICE_FILTER];
        finish_resolution_choice(header);
        return finish_event_spell_copy(
            state, repeated, request_spell_copy_target(actions, copy, role));
    }
    const int *trigger = effect_frame(state);
    if (repeated && trigger[FR_REPLICATE_COUNT] == 0) {
        return true;
    }
    const int *saved = nullptr;
    for (int index = 0; index < SPELL_COPY_SNAPSHOTS; ++index) {
        const int *row = actions.spell_copy_snapshots + index * SPELL_COPY_SNAPSHOT_WORDS;
        if (row[COPY_SNAPSHOT_TRIGGER_INSTANCE] == trigger[FR_INSTANCE]) {
            saved = row;
            break;
        }
    }
    if (!saved) {
        fail(header, ERR_UNKNOWN);
        return false;
    }
    int original_index = stack_instance_index(
        state.stack, header[H_STACK_COUNT], trigger[FR_RELATED_STACK_INSTANCE]);
    const int *original = original_index >= 0 ? state.stack + original_index * FRAME_WORDS
                                              : saved + SPELL_COPY_SNAPSHOT_FRAME;
    int definition_id = saved[COPY_SNAPSHOT_DEFINITION];
    int printed_definition = saved[COPY_SNAPSHOT_PRINTED_DEFINITION];
    if (original_index >= 0) {
        definition_id = state.objects[original[FR_SOURCE] * OBJECT_WORDS + F_DEFINITION];
        printed_definition =
            state.objects[original[FR_SOURCE] * OBJECT_WORDS + F_PRINTED_DEFINITION];
    }
    if (header[H_STACK_COUNT] >= QUEUE || header[H_NEXT_INSTANCE] == 2147483647) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    int slot = preparation_copy_slot(actions, original[FR_SOURCE]);
    if (!slot) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    int *object = state.objects + slot * OBJECT_WORDS;
    int incarnation = object[F_INCARNATION] + 1;
    const int *definition = card_definition(actions, definition_id);
    if (!definition ||
        (definition[CARD_KIND] != CARD_KIND_INSTANT && definition[CARD_KIND] != CARD_KIND_SORCERY &&
            !ordinary_permanent_kind(definition[CARD_KIND]))) {
        fail(header, ERR_UNSUPPORTED);
        return false;
    }
    int controller = trigger[FR_CONTROLLER];
    for (int field = 0; field < OBJECT_WORDS; ++field) {
        object[field] = 0;
    }
    object[F_INCARNATION] = incarnation;
    object[F_ZONE] = Z_STACK;
    object[F_OWNER] = object[F_CONTROLLER] = controller;
    object[F_DEFINITION] = definition_id;
    object[F_PRINTED_DEFINITION] = printed_definition;
    object[F_CREATURE] = object[F_PRINTED_CREATURE] = !!(definition[CARD_TYPES] & TYPE_CREATURE);
    object[F_SPELL_COPY] = COPY_KIND_SPELL;
    initialize_printed_characteristics(actions, slot, definition);
    int copied[FRAME_WORDS];
    for (int word = 0; word < FRAME_WORDS; ++word) {
        copied[word] = original[word];
    }
    int top = header[H_STACK_COUNT] - 1;
    for (int word = 0; word < FRAME_WORDS; ++word) {
        state.stack[(top + 1) * FRAME_WORDS + word] = state.stack[top * FRAME_WORDS + word];
    }
    ++header[H_STACK_COUNT];
    int *copy = state.stack + top * FRAME_WORDS;
    for (int word = 0; word < FRAME_WORDS; ++word) {
        copy[word] = copied[word];
    }
    copy[FR_SOURCE] = slot;
    copy[FR_INCARNATION] = incarnation;
    copy[FR_CONTROLLER] = controller;
    copy[FR_INSTANCE] = header[H_NEXT_INSTANCE]++;
    copy[FR_CAST_ORIGIN] = CAST_ORIGIN_UNCAST;
    state.stats[slot * STAT_WORDS + STAT_MANA_VALUE] +=
        copy[FR_CHOSEN_X] * definition[CARD_X_SYMBOLS];
    copy[FR_EVENT_SUBJECT] = slot;
    copy[FR_EVENT_SUBJECT_INCARNATION] = incarnation;
    copy[FR_LIBRARY_PLACEMENT_RESULT] = 0;
    copy[FR_DAMAGE_RESULT_READY] = 0;
    copy[FR_DAMAGE_RESULT_ACTUAL] = 0;
    copy[FR_DAMAGE_RESULT_EXCESS] = 0;
    copy[FR_GROUPED_DISCARD_FIRST_SLOT] = 0;
    copy[FR_GROUPED_DISCARD_FIRST_INCARNATION] = 0;
    copy[FR_EFFECT_DISCARD_NONLAND_COUNT] = 0;
    copy[FR_TARGET_GROUP_LIMIT] = 0; // This service copies spells, not reflexive abilities.
    copy[FR_COPY_TARGET_ELIGIBLE] = 0;
    return finish_event_spell_copy(state, repeated, request_spell_copy_target(actions, copy, 0));
}
