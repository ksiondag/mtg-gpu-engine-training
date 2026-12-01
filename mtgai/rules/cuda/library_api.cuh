// Library membership/rank view shared only by its actual consumers.
// Public movement disclosure is shared by mill and top-card exile.
struct PublicLibraryMove {
    int slot;
    int definition;
    int creature;
};

__device__ bool prepare_public_library_moves(const EffectState &state, int player, int count,
    int destination, PublicLibraryMove *plan, int &consumed);

struct LibraryView {
    int count;
    int top;
};

__device__ bool inspect_library(int *header, const int *objects, const int *turn_objects, int slots,
    int player, LibraryView &view);

__device__ bool shuffle_below(unsigned int &state, unsigned int bound, int &result);
__device__ unsigned int shuffle_random(unsigned int &state);

__device__ void remove_library_top(
    const int *objects, int *turn_objects, int slots, int player, int removed);

// Partial permutation knowledge is an interval, never a sampled hidden rank.
__device__ inline void clear_library_interval(int *row) {
    row[TO_LIBRARY_LOWER_PLUS_ONE] = row[TO_LIBRARY_UPPER_PLUS_ONE] = 0;
}

__device__ inline int library_lower(const int *row) {
    return row[TO_LIBRARY_RANK] >= 0        ? row[TO_LIBRARY_RANK]
           : row[TO_LIBRARY_LOWER_PLUS_ONE] ? row[TO_LIBRARY_LOWER_PLUS_ONE] - 1
                                            : 0;
}

__device__ inline int library_upper(const int *row, int count) {
    return row[TO_LIBRARY_RANK] >= 0        ? row[TO_LIBRARY_RANK]
           : row[TO_LIBRARY_UPPER_PLUS_ONE] ? row[TO_LIBRARY_UPPER_PLUS_ONE] - 1
                                            : count - 1;
}

__device__ inline bool library_position_allowed(const int *row, int rank, int count) {
    return rank >= library_lower(row) && rank <= library_upper(row, count);
}

__device__ inline void set_library_interval(int *row, int lower, int upper) {
    row[TO_LIBRARY_RANK] = lower == upper ? lower : -1;
    row[TO_LIBRARY_LOWER_PLUS_ONE] = lower == upper ? 0 : lower + 1;
    row[TO_LIBRARY_UPPER_PLUS_ONE] = lower == upper ? 0 : upper + 1;
}

__device__ void remove_known_library_position(
    const int *objects, int *turn_objects, int slots, int player, int removed, int rank);

__device__ void remove_unknown_library_position(
    const int *objects, int *turn_objects, int slots, int player, int removed, int count);

__device__ bool library_permutation_feasible(int *header, const int *objects,
    const int *turn_objects, int slots, int player, int count, const int *proposed_slots,
    const int *proposed_ranks, int proposed_count);
__device__ bool preflight_library_positions(
    const ActionState &state, int player, const int *selected, int first_rank, int count);

__device__ bool preflight_library_graveyard_history(
    const ActionState &state, const int *selected, int count, int destination);

// Extra banks retain only position bounds; physical lifetimes remain shared.
__device__ int library_permutation_error(const int *objects, const int *turn_objects,
    const int *positions, int slots, int player, int count, const int *proposed_slots,
    const int *proposed_ranks, int proposed_count, int bank);
__device__ bool inspect_library_banks(const ActionState &state, int player, LibraryView &view);
__device__ bool preflight_library_banks(const ActionState &state, int player, const int *selected,
    int first_rank, int count, unsigned int &survivors);
__device__ void commit_library_bank_removal(
    const ActionState &state, int player, int removed, int rank, int count, unsigned int survivors);
__device__ bool preflight_library_bank_placement(
    const ActionState &state, int player, int count, bool fork);
__device__ void commit_library_bank_placement(
    const ActionState &state, int player, int slot, int count, int placement, bool unresolved);
__device__ void apply_library_placement_observation(const ActionState &state, const int *command);
