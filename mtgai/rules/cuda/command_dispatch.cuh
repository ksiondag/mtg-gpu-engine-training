__device__ void apply_command(int *header, int *objects, int *subscriptions, int *events,
    int *pending, int *stack, int *mana, int *look_history, int *target_options, int *stats,
    int *effects, int *combat, const int *declarations, const int *selections,
    int selection_capacity, const int *commands, const int *moves, int move_count, int slots,
    int *logs, bool tracing, const ActionState &actions, const int *announcements,
    const int *payments, int payment_capacity, const int *action_observations) {
    const int *command = commands + header[H_COMMAND] * COMMAND_WORDS;
    int kind = command[C_KIND];
    bool transaction = header[H_MODE] == M_ANNOUNCEMENT;
    if (transaction && kind != CMD_ANNOUNCE && kind != CMD_COMPLETE_ANNOUNCEMENT &&
        kind != CMD_BEGIN_MANA && kind != CMD_SELECT_ANNOUNCEMENT) {
        fail(header, ERR_COMMAND);
        return;
    }
    if (transaction &&
        (command[3] != header[H_ANNOUNCEMENT_FRAME] || !header[H_STACK_COUNT] ||
            stack[(header[H_STACK_COUNT] - 1) * FRAME_WORDS + FR_INSTANCE] != command[3] ||
            stack[(header[H_STACK_COUNT] - 1) * FRAME_WORDS + FR_CONTROLLER] !=
                command[ANN_CMD_PLAYER])) {
        fail(header, ERR_COMMAND);
        return;
    }
    if (kind == CMD_VALIDATE_CHARACTERISTICS) {
        if (header[H_MODE] != M_IDLE || header[H_COMMAND] != 0 || header[H_STACK_COUNT] ||
            header[H_PENDING_COUNT]) {
            fail(header, ERR_COMMAND);
            return;
        }
        if (!recalculate_stats(header, objects, stats, effects, slots, subscriptions, true,
                {actions.definitions, actions.definition_count, actions.colors,
                    actions.search_definitions, actions.search_definition_count})) {
            return;
        }
    } else if (kind == CMD_PAY_UNLESS) {
        apply_unless_payment(actions, command, announcements, payments, payment_capacity);
        if (header[H_MODE] == M_ERROR || header[H_MODE] == M_ACTION_OBSERVATION) {
            return;
        }
    } else if (kind == CMD_ASSIGN_DAMAGE) {
        assign_combat_damage(
            header, objects, stats, declarations, command, events, slots, logs, tracing);
        if (header[H_MODE] == M_ERROR) {
            return;
        }
    } else if (kind == CMD_ANNOUNCE || kind == CMD_BEGIN_ANNOUNCEMENT ||
               kind == CMD_COMPLETE_ANNOUNCEMENT || kind == CMD_BEGIN_MANA ||
               kind == CMD_SELECT_ANNOUNCEMENT) {
        int index = command[ANN_CMD_INDEX];
        if (index < 0 || index >= header[H_ANNOUNCEMENT_COUNT]) {
            fail(header, ERR_COMMAND);
            return;
        }
        const int *request = announcements + index * ANNOUNCEMENT_WORDS;
        if (kind == CMD_SELECT_ANNOUNCEMENT) {
            select_announcement(actions, request, command[ANN_CMD_PLAYER], command[3]);
            if (header[H_MODE] != M_ERROR) {
                ++header[H_COMMAND];
            }
            return;
        }
        if (kind == CMD_COMPLETE_ANNOUNCEMENT) {
            complete_announcement(
                actions, request, command[ANN_CMD_PLAYER], command[3], payments, payment_capacity);
            if (header[H_MODE] != M_ERROR) {
                ++header[H_COMMAND];
            }
            return;
        }
        if (kind == CMD_BEGIN_MANA) {
            begin_pending_mana(actions, request, command[ANN_CMD_PLAYER], command[3]);
            if (header[H_MODE] != M_ERROR) {
                ++header[H_COMMAND];
            }
            return;
        }
        if (!announce_action(actions, request, command[ANN_CMD_PLAYER], payments, payment_capacity,
                action_observations, kind == CMD_BEGIN_ANNOUNCEMENT)) {
            if (header[H_MODE] == M_OBJECT_CHOICE &&
                (header[H_CHOICE_KIND] == CHOICE_KIND_ENTRY_COLOR ||
                    header[H_CHOICE_KIND] == CHOICE_KIND_ENTRY_BEHOLD) &&
                !header[H_CHOICE_FRAME]) {
                header[H_ENTRY_ANNOUNCEMENT] = index;
                ++header[H_COMMAND];
            }
            return;
        }
    } else if (kind == CMD_DRIVE_TURN) {
        if (header[H_TURN_DRIVEN] || (header[H_MODE] != M_IDLE && header[H_MODE] != M_PRIORITY) ||
            header[H_STACK_COUNT] || header[H_PENDING_COUNT] ||
            !supported_priority_root(header[H_TURN_STEP]) || header[H_ACTIVE] < 0 ||
            header[H_ACTIVE] >= PLAYER_COUNT || header[H_PRIORITY] < 0 ||
            header[H_PRIORITY] >= PLAYER_COUNT || command[DRIVE_CMD_BOUNDARY_GROUP] < 0) {
            fail(header, ERR_COMMAND);
            return;
        }
        header[H_TURN_DRIVEN] = 1;
        header[H_BOUNDARY_GROUP] = command[DRIVE_CMD_BOUNDARY_GROUP];
        header[H_MODE] = M_PRIORITY;
    } else if (kind == CMD_DISCARD_TO_LIMIT) {
        if (header[H_MODE] != M_TURN_ACTION || header[H_TURN_STEP] != STEP_CLEANUP) {
            fail(header, ERR_COMMAND);
            return;
        }
        discard_to_limit(actions, selections, selection_capacity, command);
        if (header[H_MODE] == M_ERROR) {
            return;
        }
    } else if (kind == CMD_DECLARE_ATTACKERS || kind == CMD_DECLARE_BLOCKERS) {
        int required =
            kind == CMD_DECLARE_ATTACKERS ? STEP_DECLARE_ATTACKERS : STEP_DECLARE_BLOCKERS;
        if (header[H_MODE] != M_TURN_ACTION || header[H_TURN_STEP] != required) {
            fail(header, ERR_COMMAND);
            return;
        }
        // Imported roots and current continuous grants use the same derived
        // characteristics as ordinary post-resolution states. Validate choices
        // against the current world before committing combat membership.
        if (!recalculate_stats(header, objects, stats, effects, slots, subscriptions, false,
                {actions.definitions, actions.definition_count, actions.colors,
                    actions.search_definitions, actions.search_definition_count})) {
            return;
        }
        if (kind == CMD_DECLARE_ATTACKERS) {
            declare_attackers(actions.source_info->effects, header, objects, stats, combat,
                declarations, command, events, slots, logs, tracing,
                {actions.definitions, actions.definition_count}, subscriptions,
                actions.look_history, actions.look_known, actions.turn_objects);
        } else {
            declare_blockers(header, objects, stats, combat, declarations, command, events, slots,
                logs, tracing, {actions.definitions, actions.definition_count});
        }
        if (header[H_MODE] == M_ERROR) {
            return;
        }
    } else if (kind == CMD_ORDER) {
        int index = command[ORDER_CMD_PENDING_INDEX], player = command[ORDER_CMD_PLAYER];
        if (!valid_order_choice(header, pending, index, player)) {
            fail(header, ERR_COMMAND);
            return;
        }
        push_trigger(header, pending, stack, index, logs, tracing);
        if (header[H_MODE] != M_ERROR) {
            place_or_order(header, objects, pending, stack, target_options, slots, logs, tracing,
                stats, {actions.definitions, actions.definition_count, actions.colors}, false,
                combat, actions.turn_objects);
        }
    } else if (kind == CMD_TRIGGER_MODE) {
        if (header[H_MODE] != M_TRIGGER_MODE || !header[H_STACK_COUNT]) {
            fail(header, ERR_COMMAND);
            return;
        }
        int *item = stack + (header[H_STACK_COUNT] - 1) * FRAME_WORDS;
        const int *selected = nullptr;
        for (int index = 0; index < actions.spell_mode_count; ++index) {
            const int *mode = actions.spell_modes + index * SPELL_MODE_WORDS;
            if (mode[SPELL_MODE_TRIGGER_PARENT] == item[FR_MODAL_PARENT] &&
                mode[SPELL_MODE_SELECTION] == command[1]) {
                selected = mode;
            }
        }
        if (!selected || command[2] != item[FR_CONTROLLER] || !item[FR_MODAL_PARENT]) {
            fail(header, ERR_COMMAND);
            return;
        }
        int index = int(selected - actions.spell_modes) / SPELL_MODE_WORDS;
        int legal = trigger_mode_choice(header, objects, stack, stats, actions.spell_modes,
            actions.spell_mode_count, index, command[2], slots,
            {actions.definitions, actions.definition_count, actions.colors}, combat,
            actions.turn_objects);
        if (legal != 1) {
            fail(header, legal == -1 ? ERR_UNKNOWN : legal == -2 ? ERR_PROGRAM : ERR_COMMAND);
            return;
        }
        item[FR_ABILITY] = selected[SPELL_MODE_ABILITY];
        item[FR_SELECTED_MODES] = selected[SPELL_MODE_SELECTED_MODES];
        item[FR_PROGRAM] = selected[SPELL_MODE_PROGRAM];
        item[FR_TARGET_FILTER] = selected[SPELL_MODE_TARGET_FILTER];
        item[FR_SECONDARY_TARGET_FILTER] = selected[SPELL_MODE_SECONDARY_TARGET_FILTER];
        item[FR_MODAL_PARENT] = 0;
        place_or_order(header, objects, pending, stack, target_options, slots, logs, tracing, stats,
            {actions.definitions, actions.definition_count, actions.colors}, false, combat,
            actions.turn_objects);
    } else if (kind == CMD_TARGET) {
        if (header[H_MODE] != M_TARGET || !header[H_STACK_COUNT]) {
            fail(header, ERR_COMMAND);
            return;
        }
        int *item = stack + (header[H_STACK_COUNT] - 1) * FRAME_WORDS;
        int slot = command[TARGET_CMD_SLOT];
        if (target_set_pending(item)) {
            int group = item[FR_TARGET_SET_CURSOR];
            if (command[TARGET_CMD_PLAYER] != item[FR_CONTROLLER] ||
                (!slot ? command[TARGET_CMD_INCARNATION] != 0
                       : !target_lifetime_matches(
                             objects, slot, command[TARGET_CMD_INCARNATION], slots) ||
                             legal_card_type_target(item, group, objects, slot, slots, stats,
                                 {actions.definitions, actions.definition_count, actions.colors},
                                 true) != 1)) {
                fail(header, ERR_COMMAND);
                return;
            }
            if (header[H_BOUNDARY_GROUP] == 2147483647 || header[H_EVENT_COUNT] > EVENTS - 8) {
                fail(header, ERR_CAPACITY);
                return;
            }
            item[FR_TARGET_SET_0_SLOT + group * 2] = slot ? slot : TARGET_SELECTION_NONE;
            item[FR_TARGET_SET_0_INCARNATION + group * 2] = command[TARGET_CMD_INCARNATION];
            ++item[FR_TARGET_SET_CURSOR];
            for (int index = 0; index < slots; ++index) {
                target_options[index] = 0;
            }
            trace(header, logs, T_TARGET, item[FR_SOURCE], item[FR_INCARNATION], item[FR_INSTANCE],
                slot, command[TARGET_CMD_INCARNATION], item[FR_EVENT_GROUP], tracing);
            ++header[H_BOUNDARY_GROUP];
            ++header[H_COMMAND];
            place_or_order(header, objects, pending, stack, target_options, slots, logs, tracing,
                stats, {actions.definitions, actions.definition_count, actions.colors}, false,
                combat, actions.turn_objects);
            if (!target_set_pending(item) && header[H_MODE] != M_ERROR) {
                begin_turn_events(header, CONT_PLACE_TRIGGERS);
                publish_targeting(actions, item);
                header[H_MODE] = M_MATCH;
            }
            return;
        }
        int role = pending_target_role(item);
        int view[FRAME_WORDS];
        target_role_frame(item, role, view);
        bool none = !slot && optional_target(view[FR_TARGET_FILTER]);
        if (role < 0 || command[TARGET_CMD_PLAYER] != item[FR_CONTROLLER] ||
            (item[FR_TARGET_GROUP_LIMIT] && role == 1 && !none && slot == item[FR_TARGET]) ||
            (none ? command[TARGET_CMD_INCARNATION] != 0
                  : (legal_target(view, objects, slot, slots, stats,
                         {actions.definitions, actions.definition_count, actions.colors},
                         {header, stack, combat, actions.turn_objects}) != 1 ||
                        !target_lifetime_matches(
                            objects, slot, command[TARGET_CMD_INCARNATION], slots)))) {
            fail(header, ERR_COMMAND);
            return;
        }
        if (header[H_BOUNDARY_GROUP] == 2147483647) {
            fail(header, ERR_CAPACITY);
            return;
        }
        item[target_role_word(item, role, FR_TARGET)] = none ? TARGET_SELECTION_NONE : slot;
        item[target_role_word(item, role, FR_TARGET_INCARNATION)] = command[TARGET_CMD_INCARNATION];
        if (item[FR_TARGET_GROUP_LIMIT] && role == 0 && none && item[FR_SECONDARY_TARGET_FILTER]) {
            item[FR_SECONDARY_TARGET] = TARGET_SELECTION_NONE;
        }
        target_role_frame(item, role, view);
        if (!none && stack_spell_profile(view[FR_TARGET_FILTER])) {
            int index =
                target_spell_index(header, stack, view, slot, command[TARGET_CMD_INCARNATION]);
            item[target_role_word(item, role, FR_RELATED_STACK_INSTANCE)] =
                index >= 0 ? stack[index * FRAME_WORDS + FR_INSTANCE] : 0;
        }
        for (int index = 0; index < slots; ++index) {
            target_options[index] = 0;
        }
        trace(header, logs, T_TARGET, item[FR_SOURCE], item[FR_INCARNATION], item[FR_INSTANCE],
            slot, view[FR_TARGET_INCARNATION], item[FR_EVENT_GROUP], tracing);
        ++header[H_BOUNDARY_GROUP];
        if (pending_target_role(item) >= 0) {
            place_or_order(header, objects, pending, stack, target_options, slots, logs, tracing,
                stats, {actions.definitions, actions.definition_count, actions.colors}, true,
                combat, actions.turn_objects);
            ++header[H_COMMAND];
            return;
        }
        begin_turn_events(header, CONT_PLACE_TRIGGERS);
        publish_targeting(actions, item);
        header[H_MODE] = M_MATCH;
    } else if (kind == CMD_PASS) {
        if (header[H_MODE] != M_PRIORITY || command[PASS_CMD_PLAYER] != header[H_PRIORITY]) {
            fail(header, ERR_COMMAND);
            return;
        }
        trace(
            header, logs, T_PASS, 0, 0, 0, command[PASS_CMD_PLAYER], header[H_PASSES], 0, tracing);
        if (++header[H_PASSES] == PLAYER_COUNT) {
            header[H_PASSES] = 0;
            header[H_PRIORITY] = header[H_ACTIVE];
            if (header[H_STACK_COUNT]) {
                const int *item = stack + (header[H_STACK_COUNT] - 1) * FRAME_WORDS;
                header[H_PC] = item[FR_PROGRAM];
                header[H_VALUE] = 0;
                // A fresh resolution owns this counter until it finishes.
                header[H_RESOLUTION_DRAWN] = 0;
                header[H_MODE] = M_RESOLVE;
            } else if (header[H_TURN_DRIVEN]) {
                advance_boundary(header, objects, stats, effects, combat, slots, events, mana,
                    look_history, logs, tracing, actions.look_known, subscriptions,
                    actions.restricted_mana,
                    {actions.definitions, actions.definition_count, actions.colors,
                        actions.search_definitions, actions.search_definition_count},
                    actions.mana_observer);
            } else {
                header[H_MODE] = M_IDLE;
            }
        } else {
            header[H_PRIORITY] = 1 - header[H_PRIORITY];
        }
    } else if (kind == CMD_MOVE_GROUP) {
        int start = command[MOVE_CMD_START], count = command[MOVE_CMD_COUNT];
        if ((header[H_MODE] != M_IDLE && header[H_MODE] != M_PRIORITY) || header[H_PENDING_COUNT] ||
            count <= 0 || count > EVENTS || start < 0 || start > move_count - count) {
            fail(header, ERR_COMMAND);
            return;
        }
        // Validate the complete group before changing any object. These are
        // internal movement-service inputs, not player actions or combat logic.
        if (header[H_CREATURE_DEATHS] > 2147483647 - count) {
            fail(header, ERR_CAPACITY);
            return;
        }
        for (int index = 0; index < count; ++index) {
            const int *movement = moves + (start + index) * MOVE_WORDS;
            if (!live_source(objects, movement[MV_SLOT], movement[MV_INCARNATION], slots) ||
                (movement[MV_DESTINATION] != Z_GRAVEYARD && movement[MV_DESTINATION] != Z_EXILE &&
                    movement[MV_DESTINATION] != Z_HAND)) {
                fail(header, ERR_STALE);
                return;
            }
            if (!validate_zone_movement(header, objects + movement[MV_SLOT] * OBJECT_WORDS,
                    movement[MV_DESTINATION], actions.source_info)) {
                return;
            }
            if (objects[movement[MV_SLOT] * OBJECT_WORDS + F_CREATURE] < 0) {
                fail(header, ERR_UNKNOWN);
                return;
            }
            for (int earlier = 0; earlier < index; ++earlier) {
                if (moves[(start + earlier) * MOVE_WORDS + MV_SLOT] == movement[MV_SLOT]) {
                    fail(header, ERR_COMMAND);
                    return;
                }
            }
        }
        int needed_facts = 0;
        for (int index = 0; index < count; ++index) {
            needed_facts += required_departure_facts(
                *actions.source_info, moves[(start + index) * MOVE_WORDS + MV_SLOT]);
        }
        if (!preflight_source_fact_space(*actions.source_info, needed_facts)) {
            return;
        }
        for (int index = 0; index < count; ++index) {
            if (!retain_departing_source(
                    *actions.source_info, moves[(start + index) * MOVE_WORDS + MV_SLOT])) {
                return;
            }
        }
        header[H_EVENT_COUNT] = 0;
        for (int index = 0; index < count; ++index) {
            const int *movement = moves + (start + index) * MOVE_WORDS;
            int *event = events + header[H_EVENT_COUNT]++ * EVENT_WORDS;
            capture_zone_movement(header, event, objects + movement[MV_SLOT] * OBJECT_WORDS,
                movement[MV_SLOT], movement[MV_DESTINATION], command[MOVE_CMD_GROUP],
                actions.source_info);
        }
        for (int index = 0; index < count; ++index) {
            commit_zone_movement(header, objects, events + index * EVENT_WORDS, logs, tracing);
        }
        if (header[H_MODE] == M_ERROR) {
            return;
        }
        header[H_EVENT] = 0;
        header[H_SCAN] = 0;
        header[H_MODE] = M_MATCH;
    } else if (kind == CMD_BEGIN_PHASE) {
        if (header[H_TURN_DRIVEN] || (header[H_MODE] != M_IDLE && header[H_MODE] != M_PRIORITY) ||
            header[H_STACK_COUNT] || header[H_PENDING_COUNT] || command[PHASE_CMD_ACTIVE] < 0 ||
            command[PHASE_CMD_ACTIVE] >= PLAYER_COUNT || command[PHASE_CMD_TURN] < header[H_TURN]) {
            fail(header, ERR_COMMAND);
            return;
        }
        // Re-observing the same boundary is not a new phase occurrence.
        if (command[PHASE_CMD_TURN_STEP] != header[H_TURN_STEP] ||
            command[PHASE_CMD_ACTIVE] != header[H_ACTIVE] ||
            command[PHASE_CMD_TURN] != header[H_TURN]) {
            if (command[PHASE_CMD_TURN] > header[H_TURN]) {
                header[H_CREATURE_DEATHS] = 0;
                // An imported boundary jump does not witness the new turn's
                // declarations. Only normal native turn progression makes the
                // previous partial turn's unknown history a known nonattack.
                for (int slot = 1; slot < slots; ++slot) {
                    const int *object = objects + slot * OBJECT_WORDS;
                    if (object[F_ZONE] == Z_BATTLEFIELD) {
                        int *history = actions.turn_objects + slot * TURN_OBJECT_WORDS;
                        history[TO_ATTACK_INCARNATION] = object[F_INCARNATION];
                        history[TO_LAST_ATTACK_TURN] = -1;
                        history[TO_ATTACK_HISTORY_TURN] = command[PHASE_CMD_TURN];
                    }
                }
                // An imported later turn has no witnessed cast prefix.
                header[H_SPELL_ACTIVITY0] = header[H_SPELL_ACTIVITY1] = -1;
                // Observing a later imported boundary does not witness its prior draws.
                header[H_CARDS_DRAWN0] = header[H_CARDS_DRAWN1] = -1;
                header[H_LIBRARY_GRAVEYARD_CARDS0] = header[H_LIBRARY_GRAVEYARD_CARDS1] = -1;
                header[H_LIFE_GAINED0] = header[H_LIFE_GAINED1] = 0;
                header[H_LIFE_GAINED_KNOWN] = 0;
                // No prior damage prefix is witnessed for an imported later turn.
                header[H_NONCOMBAT_DAMAGE_RECEIVED0] = header[H_NONCOMBAT_DAMAGE_RECEIVED1] = -1;
                header[H_LAST_NONCOMBAT_DAMAGE_RECEIVED0] =
                    header[H_LAST_NONCOMBAT_DAMAGE_RECEIVED1] = -1;
                for (int player = 0; player < PLAYER_COUNT; ++player) {
                    look_history[player] = 0;
                    actions.look_known[player] = LOOK_SCRY | LOOK_SURVEIL;
                }
            }
            header[H_TURN_STEP] = command[PHASE_CMD_TURN_STEP];
            header[H_ACTIVE] = command[PHASE_CMD_ACTIVE];
            header[H_TURN] = command[PHASE_CMD_TURN];
            for (int word = 0; word < EVENT_WORDS; ++word) {
                events[word] = 0;
            }
            events[E_KIND] = EV_PHASE_BEGAN;
            events[E_PLAYER] = command[PHASE_CMD_ACTIVE];
            events[E_TURN_STEP] = command[PHASE_CMD_TURN_STEP];
            events[E_TURN] = command[PHASE_CMD_TURN];
            events[E_GROUP] = command[PHASE_CMD_GROUP];
            header[H_EVENT] = 0;
            header[H_EVENT_COUNT] = 1;
            header[H_SCAN] = 0;
            header[H_CONTINUATION] =
                command[PHASE_CMD_TURN_STEP] == STEP_CLEANUP ? CONT_CLEANUP : CONT_PLACE_TRIGGERS;
            header[H_MODE] = M_MATCH;
            trace(header, logs, T_EVENT, 0, 0, 0, EV_PHASE_BEGAN, command[PHASE_CMD_TURN_STEP],
                command[PHASE_CMD_GROUP], tracing);
        }
    } else {
        fail(header, ERR_COMMAND);
        return;
    }
    ++header[H_COMMAND];
}
