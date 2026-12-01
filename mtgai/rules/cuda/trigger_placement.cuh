// CR 603.3b: triggers arising during stack placement wait for the next
// placement wave. Stable pending slots preserve the provider's choice indices.
__device__ bool in_placement_wave(const int *header, const int *frame) {
    return frame[FR_VALID] && frame[FR_INSTANCE] < header[H_PLACEMENT_WAVE];
}

// Shared preflight for native ORDER and read-only decision enumeration.
__device__ bool valid_order_choice(const int *header, const int *pending, int index, int player) {
    return header[H_MODE] == M_ORDER && player == header[H_ORDER_PLAYER] && index >= 0 &&
           index < QUEUE && pending[index * FRAME_WORDS + FR_CONTROLLER] == player &&
           in_placement_wave(header, pending + index * FRAME_WORDS);
}

__device__ int placement_wave_count(int *header, const int *pending) {
    int count = 0;
    for (int i = 0; i < QUEUE; ++i) {
        count += in_placement_wave(header, pending + i * FRAME_WORDS);
    }
    if (!count && header[H_PENDING_COUNT]) {
        header[H_PLACEMENT_WAVE] = header[H_NEXT_INSTANCE];
        count = header[H_PENDING_COUNT];
    }
    if (!header[H_PENDING_COUNT]) {
        header[H_PLACEMENT_WAVE] = 0;
    }
    return count;
}

__device__ int free_pending_slot(const int *pending, int rank) {
    for (int index = 0; index < QUEUE; ++index) {
        if (!pending[index * FRAME_WORDS + FR_VALID] && rank-- == 0) {
            return index;
        }
    }
    return -1;
}

__device__ void push_trigger(
    int *header, int *pending, int *stack, int index, int *logs, bool tracing) {
    int *item = pending + index * FRAME_WORDS;
    if (header[H_STACK_COUNT] >= QUEUE) {
        fail(header, ERR_CAPACITY);
        return;
    }
    int *target = stack + header[H_STACK_COUNT]++ * FRAME_WORDS;
    for (int word = 0; word < FRAME_WORDS; ++word) {
        target[word] = item[word];
    }
    item[FR_VALID] = 0;
    --header[H_PENDING_COUNT];
    trace(header, logs, T_STACK, target[FR_SOURCE], target[FR_INCARNATION], target[FR_INSTANCE],
        target[FR_ABILITY], header[H_STACK_COUNT], target[FR_EVENT_GROUP], tracing);
}

__device__ void next_order_or_priority(int *header, const int *pending) {
    header[H_PASSES] = 0;
    header[H_PRIORITY] =
        header[H_PRIORITY_RETURN] >= 0 ? header[H_PRIORITY_RETURN] : header[H_ACTIVE];
    if (!placement_wave_count(header, pending)) {
        header[H_PRIORITY_RETURN] = -1;
        header[H_MODE] = M_PRIORITY;
        return;
    }
    int player = 1 - header[H_ACTIVE];
    for (int index = 0; index < QUEUE; ++index) {
        const int *item = pending + index * FRAME_WORDS;
        if (in_placement_wave(header, item) && item[FR_CONTROLLER] == header[H_ACTIVE]) {
            player = header[H_ACTIVE];
        }
    }
    header[H_ORDER_PLAYER] = player;
    header[H_MODE] = M_ORDER;
}

__device__ void place_or_order(int *header, const int *objects, int *pending, int *stack,
    int *target_options, int slots, int *logs, bool tracing, const int *stats,
    const PublicCardTypesView &definitions = {nullptr, 0}, bool auto_singleton = true,
    const int *combat = nullptr, const int *turn_objects = nullptr) {
    for (int attempt = 0; attempt < QUEUE; ++attempt) {
        int count = placement_wave_count(header, pending);
        bool completing =
            header[H_STACK_COUNT] &&
            (pending_target_role(stack + (header[H_STACK_COUNT] - 1) * FRAME_WORDS) >= 0 ||
                target_set_pending(stack + (header[H_STACK_COUNT] - 1) * FRAME_WORDS));
        if (auto_singleton && count == 1 && !completing) {
            for (int index = 0; index < QUEUE; ++index) {
                if (in_placement_wave(header, pending + index * FRAME_WORDS)) {
                    push_trigger(header, pending, stack, index, logs, tracing);
                    if (header[H_MODE] == M_ERROR) {
                        return;
                    }
                    break;
                }
            }
        }
        if (header[H_STACK_COUNT]) {
            int *item = stack + (header[H_STACK_COUNT] - 1) * FRAME_WORDS;
            // CR603.3c/d: mode precedes targets and priority. The frame remains
            // the single parent event; selecting a child does not trigger again.
            if (item[FR_MODAL_PARENT]) {
                header[H_MODE] = M_TRIGGER_MODE;
                return;
            }
            int selected_role = pending_target_role(item);
            if (target_set_pending(item)) {
                while (target_set_pending(item)) {
                    int group = item[FR_TARGET_SET_CURSOR];
                    bool any = false;
                    target_options[0] = TARGET_OPTION_NONE;
                    for (int slot = 1; slot < slots; ++slot) {
                        int legal = legal_card_type_target(
                            item, group, objects, slot, slots, stats, definitions, true);
                        if (legal < 0) {
                            fail(header, ERR_UNKNOWN);
                            return;
                        }
                        target_options[slot] = legal;
                        any |= legal != 0;
                    }
                    if (any) {
                        header[H_MODE] = M_TARGET;
                        return;
                    }
                    item[FR_TARGET_SET_0_SLOT + group * 2] = TARGET_SELECTION_NONE;
                    ++item[FR_TARGET_SET_CURSOR];
                }
                for (int slot = 0; slot < slots; ++slot) {
                    target_options[slot] = 0;
                }
            }
            if (selected_role >= 0) {
                bool impossible = false;
                for (int role = 0; role < TARGET_ROLES; ++role) {
                    int view[FRAME_WORDS];
                    target_role_frame(item, role, view);
                    if (!view[FR_TARGET_FILTER] || view[FR_TARGET]) {
                        continue;
                    }
                    int count = 0;
                    for (int slot = 0; slot < slots + PLAYER_COUNT; ++slot) {
                        int selection =
                            slot < slots ? slot : TARGET_SELECTION_PLAYER0 - (slot - slots);
                        int result = slot == 0
                                         ? 0
                                         : legal_target(view, objects, selection, slots, stats,
                                               definitions, {header, stack, combat, turn_objects});
                        if (item[FR_TARGET_GROUP_LIMIT] && role == 1 &&
                            selection == item[FR_TARGET]) {
                            result = 0;
                        }
                        if (result < 0) {
                            fail(header, result == -1 ? ERR_UNKNOWN : ERR_PROGRAM);
                            return;
                        }
                        if (role == selected_role) {
                            if (slot < slots) {
                                target_options[slot] = result;
                            } else if (result) {
                                target_options[0] |= TARGET_OPTION_PLAYER0 << (slot - slots);
                            }
                        }
                        count += result;
                    }
                    if (!count && !optional_target(view[FR_TARGET_FILTER])) {
                        impossible = true;
                        break;
                    }
                    if (role == selected_role && optional_target(view[FR_TARGET_FILTER])) {
                        target_options[0] |= TARGET_OPTION_NONE;
                    }
                }
                if (!impossible) {
                    bool only_none = target_options[0] == TARGET_OPTION_NONE;
                    for (int slot = 1; slot < slots; ++slot) {
                        only_none = only_none && !target_options[slot];
                    }
                    if (only_none && !item[FR_SECONDARY_TARGET_FILTER]) {
                        item[target_role_word(item, selected_role, FR_TARGET)] =
                            TARGET_SELECTION_NONE;
                        for (int slot = 0; slot < slots; ++slot) {
                            target_options[slot] = 0;
                        }
                        continue;
                    }
                    header[H_MODE] = M_TARGET;
                    return;
                }
                // CR 603.3d: any impossible required role removes the trigger
                // before a partial optional choice can be offered.
                for (int slot = 0; slot < slots; ++slot) {
                    target_options[slot] = 0;
                }
                trace(header, logs, T_INVALID_TARGET, item[FR_SOURCE], item[FR_INCARNATION],
                    item[FR_INSTANCE], 0, 0, item[FR_EVENT_GROUP], tracing);
                item[FR_VALID] = 0;
                --header[H_STACK_COUNT];
                continue;
            }
        }
        // Finish a placement wave before offering the next wave's order.
        if (auto_singleton && count == 1 && header[H_PENDING_COUNT]) {
            continue;
        }
        next_order_or_priority(header, pending);
        return;
    }
    fail(header, ERR_CAPACITY);
}
