// Exact union of interval/all-different position worlds, not independent hulls.
__device__ bool library_bank_bounds(const int *turn_objects, const int *positions, int slots,
    int slot, int bank, int count, int &lower, int &upper) {
    if (bank) {
        const int *position = positions + ((long long)(bank - 1) * slots + slot) * 2;
        lower = position[0];
        upper = position[1];
    } else {
        const int *position = turn_objects + slot * TURN_OBJECT_WORDS;
        int rank = position[TO_LIBRARY_RANK];
        int lo = position[TO_LIBRARY_LOWER_PLUS_ONE];
        int hi = position[TO_LIBRARY_UPPER_PLUS_ONE];
        if (rank < -1 || lo < 0 || hi < 0 || (!!lo != !!hi) || (lo && (rank >= 0 || lo > hi))) {
            return false;
        }
        lower = library_lower(position);
        upper = library_upper(position, count);
    }
    return lower >= 0 && upper >= lower && upper < count;
}

// Return an error without publishing it: rejecting one world must not poison
// another feasible world. The ordinary single-world API uses this same matcher.
__device__ int library_permutation_error(const int *objects, const int *turn_objects,
    const int *positions, int slots, int player, int count, const int *proposed_slots,
    const int *proposed_ranks, int proposed_count, int bank) {
    if (count > LIBRARY_SHUFFLE_CAPACITY || proposed_count < 0 || proposed_count > count) {
        return ERR_CAPACITY;
    }
    int lower[LIBRARY_SHUFFLE_CAPACITY], upper[LIBRARY_SHUFFLE_CAPACITY];
    bool used[LIBRARY_SHUFFLE_CAPACITY] = {};
    int filled = 0, matched = 0;
    for (int slot = 1; slot < slots; ++slot) {
        const int *object = objects + slot * OBJECT_WORDS;
        if (object[F_ZONE] != Z_LIBRARY || object[F_OWNER] != player) {
            continue;
        }
        if (filled >= count || !library_bank_bounds(turn_objects, positions, slots, slot, bank,
                                   count, lower[filled], upper[filled])) {
            return ERR_UNKNOWN;
        }
        bool selected = false;
        for (int index = 0; index < proposed_count; ++index) {
            if (proposed_slots[index] != slot) {
                continue;
            }
            int rank = proposed_ranks[index];
            if (selected || rank < lower[filled] || rank > upper[filled]) {
                return ERR_STALE;
            }
            selected = true;
            ++matched;
            lower[filled] = upper[filled] = rank;
        }
        ++filled;
    }
    if (filled != count || matched != proposed_count) {
        return ERR_STALE;
    }
    for (int rank = 0; rank < count; ++rank) {
        int selected = -1, deadline = count;
        for (int index = 0; index < filled; ++index) {
            if (!used[index] && lower[index] <= rank && upper[index] >= rank &&
                upper[index] < deadline) {
                selected = index;
                deadline = upper[index];
            }
        }
        if (selected < 0) {
            return proposed_count ? ERR_STALE : ERR_UNKNOWN;
        }
        used[selected] = true;
    }
    return 0;
}

__device__ int library_bank_count(const ActionState &state, int player) {
    return max(1, state.header[H_LIBRARY_BANK_COUNT0 + player]);
}

__device__ bool inspect_library_banks(const ActionState &state, int player, LibraryView &view) {
    int capacity = max(1, state.header[H_LIBRARY_BANK_CAPACITY]);
    int banks = library_bank_count(state, player);
    if (state.header[H_LIBRARY_BANK_CAPACITY] < 0 || capacity > 32 ||
        state.header[H_LIBRARY_BANK_COUNT0 + player] < 0 || banks > capacity ||
        capacity - 1 > state.library_position_banks) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    if (!library_banks_active(state.header, player)) {
        return inspect_library(
            state.header, state.objects, state.turn_objects, state.slots, player, view);
    }
    view = {0, 0};
    for (int slot = 1; slot < state.slots; ++slot) {
        view.count += state.objects[slot * OBJECT_WORDS + F_ZONE] == Z_LIBRARY &&
                      state.objects[slot * OBJECT_WORDS + F_OWNER] == player;
    }
    for (int bank = 0; bank < banks; ++bank) {
        int error = library_permutation_error(state.objects, state.turn_objects,
            state.library_positions, state.slots, player, view.count, nullptr, nullptr, 0, bank);
        if (error) {
            fail(state.header, error);
            return false;
        }
        int top = 0;
        for (int slot = 1; slot < state.slots; ++slot) {
            if (state.objects[slot * OBJECT_WORDS + F_ZONE] != Z_LIBRARY ||
                state.objects[slot * OBJECT_WORDS + F_OWNER] != player) {
                continue;
            }
            int lower, upper;
            library_bank_bounds(state.turn_objects, state.library_positions, state.slots, slot,
                bank, view.count, lower, upper);
            if (lower == 0 && upper == 0) {
                top = slot;
            }
        }
        if (!bank) {
            view.top = top;
        } else if (view.top != top) {
            view.top = 0;
        }
    }
    return true;
}

__device__ bool preflight_library_banks(const ActionState &state, int player, const int *selected,
    int first_rank, int count, unsigned int &survivors) {
    LibraryView view;
    if (!inspect_library_banks(state, player, view)) {
        return false;
    }
    if (count < 0 || count > LIBRARY_SHUFFLE_CAPACITY) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    int ranks[LIBRARY_SHUFFLE_CAPACITY];
    for (int index = 0; index < count; ++index) {
        ranks[index] = first_rank + index;
    }
    survivors = 0;
    for (int bank = 0; bank < library_bank_count(state, player); ++bank) {
        int error = library_permutation_error(state.objects, state.turn_objects,
            state.library_positions, state.slots, player, view.count, selected, ranks, count, bank);
        if (error == ERR_STALE) {
            continue;
        }
        if (error) {
            fail(state.header, error);
            return false;
        }
        survivors |= 1U << bank;
    }
    if (!survivors) {
        fail(state.header, ERR_STALE);
        return false;
    }
    return true;
}

__device__ void set_library_bank_bounds(
    const ActionState &state, int bank, int slot, int lower, int upper) {
    if (!bank) {
        set_library_interval(state.turn_objects + slot * TURN_OBJECT_WORDS, lower, upper);
    } else {
        int *position = state.library_positions + ((long long)(bank - 1) * state.slots + slot) * 2;
        position[0] = lower;
        position[1] = upper;
    }
}

__device__ void commit_library_bank_removal(const ActionState &state, int player, int removed,
    int rank, int count, unsigned int survivors) {
    int output = 0;
    for (int bank = 0; bank < library_bank_count(state, player); ++bank) {
        if (!(survivors & (1U << bank))) {
            continue;
        }
        for (int slot = 1; slot < state.slots; ++slot) {
            if (slot == removed || state.objects[slot * OBJECT_WORDS + F_ZONE] != Z_LIBRARY ||
                state.objects[slot * OBJECT_WORDS + F_OWNER] != player) {
                continue;
            }
            int lower, upper;
            library_bank_bounds(state.turn_objects, state.library_positions, state.slots, slot,
                bank, count, lower, upper);
            set_library_bank_bounds(
                state, output, slot, lower - (lower > rank), upper - (upper >= rank));
        }
        ++output;
    }
    state.header[H_LIBRARY_BANK_COUNT0 + player] = output > 1 ? output : 0;
    int *departed = state.turn_objects + removed * TURN_OBJECT_WORDS;
    departed[TO_LIBRARY_RANK] = -1;
    clear_library_interval(departed);
}

__device__ bool preflight_library_bank_placement(
    const ActionState &state, int player, int count, bool fork) {
    int banks = library_bank_count(state, player);
    int capacity = max(1, state.header[H_LIBRARY_BANK_CAPACITY]);
    int needed = fork && count ? banks * 2 : banks;
    if (count >= LIBRARY_SHUFFLE_CAPACITY || needed > capacity ||
        capacity - 1 > state.library_position_banks) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    return true;
}

__device__ void commit_library_bank_placement(
    const ActionState &state, int player, int slot, int count, int placement, bool unresolved) {
    int banks = library_bank_count(state, player);
    // Copy BOTTOM worlds before changing any old TOP world, including bank0.
    if (unresolved && count) {
        for (int bank = 0; bank < banks; ++bank) {
            for (int other = 1; other < state.slots; ++other) {
                if (other == slot || state.objects[other * OBJECT_WORDS + F_ZONE] != Z_LIBRARY ||
                    state.objects[other * OBJECT_WORDS + F_OWNER] != player) {
                    continue;
                }
                int lower, upper;
                library_bank_bounds(state.turn_objects, state.library_positions, state.slots, other,
                    bank, count, lower, upper);
                set_library_bank_bounds(state, bank + banks, other, lower, upper);
            }
            set_library_bank_bounds(state, bank + banks, slot, count, count);
        }
    }
    bool top = unresolved || placement == LIBRARY_PLACEMENT_TOP;
    for (int bank = 0; bank < banks; ++bank) {
        if (top) {
            for (int other = 1; other < state.slots; ++other) {
                if (other == slot || state.objects[other * OBJECT_WORDS + F_ZONE] != Z_LIBRARY ||
                    state.objects[other * OBJECT_WORDS + F_OWNER] != player) {
                    continue;
                }
                int lower, upper;
                library_bank_bounds(state.turn_objects, state.library_positions, state.slots, other,
                    bank, count, lower, upper);
                set_library_bank_bounds(state, bank, other, lower + 1, upper + 1);
            }
        }
        set_library_bank_bounds(state, bank, slot, top ? 0 : count, top ? 0 : count);
    }
    if (unresolved && count) {
        state.header[H_LIBRARY_BANK_COUNT0 + player] = banks * 2;
    }
}

// Replay fact is bound to the current typed frame/request/lifetime. No endpoint
// answer is recorded and the policy menu remains exactly TOP and BOTTOM.
__device__ void apply_library_placement_observation(const ActionState &state, const int *command) {
    int *header = state.header;
    if (command[C_KIND] != CMD_OBSERVE_LIBRARY_PLACEMENT ||
        header[H_CHOICE_KIND] != CHOICE_KIND_LIBRARY_PLACEMENT ||
        command[1] != header[H_CHOICE_REQUEST] || command[2] != header[H_CHOICE_FRAME] ||
        command[3] != header[H_CHOICE_SUBJECT] ||
        command[4] != header[H_CHOICE_SUBJECT_INCARNATION] || header[H_STACK_COUNT] <= 0) {
        fail(header, ERR_STALE);
        return;
    }
    const int *frame = state.stack + (header[H_STACK_COUNT] - 1) * FRAME_WORDS;
    int slot = command[3], pc = frame[FR_PROGRAM];
    if (frame[FR_INSTANCE] != command[2] || frame[FR_TARGET] != slot ||
        frame[FR_TARGET_INCARNATION] != command[4] ||
        !source_in_zone(state.objects, slot, command[4], state.slots, Z_BATTLEFIELD) ||
        state.objects[slot * OBJECT_WORDS + F_OWNER] != header[H_CHOICE_PLAYER]) {
        fail(header, ERR_STALE);
        return;
    }
    if (state.objects[slot * OBJECT_WORDS + F_TOKEN] != 0 ||
        state.objects[slot * OBJECT_WORDS + F_SPELL_COPY] != COPY_KIND_NONE || pc < 0 ||
        pc + 1 >= state.source_info->program_count ||
        state.programs[pc * PROGRAM_WORDS] != OP_MOVE_TARGET_OWNER_LIBRARY ||
        state.programs[(pc + 1) * PROGRAM_WORDS] != OP_END ||
        state.programs[pc * PROGRAM_WORDS + 1] || state.programs[pc * PROGRAM_WORDS + 2] ||
        state.programs[(pc + 1) * PROGRAM_WORDS + 1] ||
        state.programs[(pc + 1) * PROGRAM_WORDS + 2] || header[H_PC] != pc) {
        fail(header, ERR_UNSUPPORTED);
        return;
    }
    header[H_LIBRARY_REPLAY_REQUEST] = command[1];
    ++header[H_COMMAND];
    header[H_MODE] = M_RESOLVE;
}
