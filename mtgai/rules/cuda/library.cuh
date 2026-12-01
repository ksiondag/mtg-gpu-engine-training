// Certify the complete permutation with additional event-time exact positions.
// Matching is preflight scratch only; no assignment is published or retained.
__device__ bool library_permutation_feasible(int *header, const int *objects,
    const int *turn_objects, int slots, int player, int count, const int *proposed_slots,
    const int *proposed_ranks, int proposed_count) {
    int error = library_permutation_error(objects, turn_objects, nullptr, slots, player, count,
        proposed_slots, proposed_ranks, proposed_count, 0);
    if (error) {
        fail(header, error);
    }
    return !error;
}

__device__ bool preflight_library_positions(
    const ActionState &state, int player, const int *selected, int first_rank, int count) {
    if (!require_single_library_bank(state.header, player)) {
        return false;
    }
    LibraryView library;
    if (!inspect_library(
            state.header, state.objects, state.turn_objects, state.slots, player, library)) {
        return false;
    }
    int ranks[LIBRARY_SHUFFLE_CAPACITY];
    if (count < 0 || count > LIBRARY_SHUFFLE_CAPACITY) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    bool bounded = false;
    for (int slot = 1; slot < state.slots; ++slot) {
        if (state.objects[slot * OBJECT_WORDS + F_ZONE] == Z_LIBRARY &&
            state.objects[slot * OBJECT_WORDS + F_OWNER] == player) {
            bounded |=
                state.turn_objects[slot * TURN_OBJECT_WORDS + TO_LIBRARY_LOWER_PLUS_ONE] != 0;
        }
    }
    for (int index = 0; index < count; ++index) {
        int slot = selected[index];
        ranks[index] = first_rank + index;
        if (slot <= 0 || slot >= state.slots ||
            state.objects[slot * OBJECT_WORDS + F_ZONE] != Z_LIBRARY ||
            state.objects[slot * OBJECT_WORDS + F_OWNER] != player || ranks[index] < 0 ||
            ranks[index] >= library.count ||
            !library_position_allowed(
                state.turn_objects + slot * TURN_OBJECT_WORDS, ranks[index], library.count)) {
            fail(state.header, ERR_STALE);
            return false;
        }
        for (int earlier = 0; earlier < index; ++earlier) {
            if (selected[earlier] == slot) {
                fail(state.header, ERR_STALE);
                return false;
            }
        }
    }
    return !bounded || library_permutation_feasible(state.header, state.objects, state.turn_objects,
                           state.slots, player, library.count, selected, ranks, count);
}

// Library ranks are known absolute positions; unrepresented positions stay -1.
// This supports a known top/bottom without inventing the intervening order.
__device__ bool inspect_library(int *header, const int *objects, const int *turn_objects, int slots,
    int player, LibraryView &view) {
    view = {0, 0};
    int maximum = -1;
    bool bounded = false;
    unsigned long long low = 0, high = 0;
    for (int slot = 1; slot < slots; ++slot) {
        const int *obj = objects + slot * OBJECT_WORDS;
        if (obj[F_ZONE] != Z_LIBRARY || obj[F_OWNER] != player) {
            continue;
        }
        ++view.count;
        const int *position = turn_objects + slot * TURN_OBJECT_WORDS;
        int rank = position[TO_LIBRARY_RANK];
        int lower = position[TO_LIBRARY_LOWER_PLUS_ONE],
            upper = position[TO_LIBRARY_UPPER_PLUS_ONE];
        if (lower < 0 || upper < 0 || (!!lower != !!upper) ||
            (lower && (lower > upper || upper > slots || rank >= 0))) {
            fail(header, ERR_UNKNOWN);
            return false;
        }
        bounded |= lower != 0;
        if (rank < -1 || rank >= slots) {
            fail(header, ERR_UNKNOWN);
            return false;
        }
        if (rank < 0) {
            continue;
        }
        maximum = rank > maximum ? rank : maximum;
        if (rank < 128) {
            unsigned long long &mask = rank < 64 ? low : high;
            unsigned long long bit = 1ULL << (rank % 64);
            if (mask & bit) {
                fail(header, ERR_UNKNOWN);
                return false;
            }
            mask |= bit;
        } else {
            // Larger represented decks retain the same semantics; ordinary
            // limited decks take the constant-size mask path above.
            for (int earlier = 1; earlier < slot; ++earlier) {
                const int *other = objects + earlier * OBJECT_WORDS;
                if (other[F_ZONE] == Z_LIBRARY && other[F_OWNER] == player &&
                    turn_objects[earlier * TURN_OBJECT_WORDS + TO_LIBRARY_RANK] == rank) {
                    fail(header, ERR_UNKNOWN);
                    return false;
                }
            }
        }
        if (!rank) {
            view.top = slot;
        }
    }
    if (maximum >= view.count) {
        fail(header, ERR_UNKNOWN);
        return false;
    }
    if (bounded && !library_permutation_feasible(header, objects, turn_objects, slots, player,
                       view.count, nullptr, nullptr, 0)) {
        return false;
    }
    return true;
}

// Caller has validated this object's exact absolute rank. Unknown-position
// removals require a distinct knowledge update, never a guessed ordering.
__device__ void remove_known_library_position(
    const int *objects, int *turn_objects, int slots, int player, int removed, int rank) {
    int *departed = turn_objects + removed * TURN_OBJECT_WORDS;
    departed[TO_LIBRARY_RANK] = -1;
    clear_library_interval(departed);
    for (int slot = 1; slot < slots; ++slot) {
        if (slot == removed || objects[slot * OBJECT_WORDS + F_ZONE] != Z_LIBRARY ||
            objects[slot * OBJECT_WORDS + F_OWNER] != player) {
            continue;
        }
        int *position = turn_objects + slot * TURN_OBJECT_WORDS;
        if (position[TO_LIBRARY_RANK] > rank) {
            --position[TO_LIBRARY_RANK];
        } else if (position[TO_LIBRARY_LOWER_PLUS_ONE]) {
            int lower = position[TO_LIBRARY_LOWER_PLUS_ONE] - 1;
            int upper = position[TO_LIBRARY_UPPER_PLUS_ONE] - 1;
            set_library_interval(position, lower - (lower > rank), upper - (upper >= rank));
        }
    }
}

__device__ void remove_library_top(
    const int *objects, int *turn_objects, int slots, int player, int removed) {
    remove_known_library_position(objects, turn_objects, slots, player, removed, 0);
}

// Removing a card at an unknown permitted position widens affected exact ranks
// to conservative intervals. Never pick a hidden rank to keep an exact order.
__device__ void remove_unknown_library_position(
    const int *objects, int *turn_objects, int slots, int player, int removed, int count) {
    const int *departed = turn_objects + removed * TURN_OBJECT_WORDS;
    int removed_lower = library_lower(departed), removed_upper = library_upper(departed, count);
    for (int slot = 1; slot < slots; ++slot) {
        if (slot == removed || objects[slot * OBJECT_WORDS + F_ZONE] != Z_LIBRARY ||
            objects[slot * OBJECT_WORDS + F_OWNER] != player) {
            continue;
        }
        int *position = turn_objects + slot * TURN_OBJECT_WORDS;
        int lower = library_lower(position), upper = library_upper(position, count);
        lower -= removed_lower < lower;
        upper -= removed_upper <= upper;
        if (upper >= count - 1) {
            upper = count - 2;
        }
        set_library_interval(position, lower, upper);
    }
    int *position = turn_objects + removed * TURN_OBJECT_WORDS;
    position[TO_LIBRARY_RANK] = -1;
    clear_library_interval(position);
}
