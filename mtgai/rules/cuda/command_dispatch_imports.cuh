// Private imports of existing main-owned services; no rule bodies or persistent state.
__device__ void apply_unless_payment(const ActionState &state, const int *command,
    const int *requests, const int *payments, int payment_capacity);
__device__ bool supported_priority_root(int step);
__device__ void discard_to_limit(
    const ActionState &state, const int *selections, int selection_capacity, const int *command);
__device__ bool valid_order_choice(const int *header, const int *pending, int index, int player);
__device__ void push_trigger(
    int *header, int *pending, int *stack, int index, int *logs, bool tracing);
__device__ void place_or_order(int *header, const int *objects, int *pending, int *stack,
    int *target_options, int slots, int *logs, bool tracing, const int *stats,
    const PublicCardTypesView &definitions, bool auto_singleton, const int *combat,
    const int *turn_objects);
__device__ void advance_boundary(int *header, int *objects, int *stats, int *effects, int *combat,
    int slots, int *events, int *mana, int *look_history, int *logs, bool tracing, int *look_known,
    const int *subscriptions, int *restricted_mana, const PublicCardTypesView &definitions,
    const ManaObservationView &mana_observer);

__device__ int trigger_mode_choice(const int *header, const int *objects, const int *stack,
    const int *stats, const int *modes, int mode_count, int index, int player, int slots,
    const PublicCardTypesView &definitions, const int *combat, const int *turn_objects);
