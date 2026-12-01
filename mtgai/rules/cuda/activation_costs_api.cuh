// Activation cost exports and the existing discard-producer import.
// Split consumers: main.cu, announcement.cu and activation_costs.cu.
// main owns mana_cost.cuh; its generic finalizer definition precedes its callers.
__device__ bool finalize_generic_mana_cost(
    int *header, ManaCostView &cost, long long increases, long long reductions);

__device__ bool validate_activation_tap_cost(const ActionState &state, int slot, const int *ability,
    const int *request, int player, const int *payments);

__device__ int source_move_cost_events(const int *ability);

// observed_creature is borrowed public hand-face knowledge for preflight;
// the caller still publishes that face only after the complete cost succeeds.
__device__ bool validate_source_move_cost(const ActionState &state, int slot, const int *ability,
    int payment_departures, int observed_creature = -1);

__device__ void commit_source_move_cost(
    const ActionState &state, int slot, const int *ability, const int *frame);

__device__ bool validate_selected_sacrifice(const ActionState &state, int source, int types,
    bool exclude_source, const int *request, int player, const int *payments,
    int &payment_departures);

__device__ bool validate_selected_sacrifice_cost(const ActionState &state, int source,
    const int *ability, const int *request, int player, const int *payments,
    int &payment_departures);

__device__ void commit_selected_sacrifice_cost(
    const ActionState &state, const int *ability, const int *request, int player, int instance);

__device__ void publish_discard(const ActionState &state, int slot, int player, int instance);

// Shared producer body remains in the main object; costs borrow its plan only.
__device__ bool prepare_discard(const ActionState &state, int slot, int player, DiscardPlan &plan);
__device__ bool commit_discard_movement(
    const ActionState &state, const DiscardPlan &plan, int player, int instance);
__device__ bool validate_selected_discard_cost(const ActionState &state, int selected_discard,
    const int *request, int player, int payment_departures, DiscardPlan &plan);

__device__ void commit_selected_discard_cost(
    const ActionState &state, const DiscardPlan &plan, int player, int instance);

__device__ bool validate_selected_tap_cost(const ActionState &state, int source, const int *ability,
    const int *request, int player, const int *payments);
__device__ void commit_selected_tap_cost(
    const ActionState &state, const int *ability, const int *request, int player);

__device__ bool total_activation_mana_cost(
    const ActionState &state, const int *ability, const int *request, ManaCostView &cost);

__device__ bool preflight_discard_history(const ActionState &state, int player, int count);

__device__ bool validate_selected_graveyard_exile_cost(const ActionState &state, int source,
    const int *ability, const int *request, int player, int &payment_departures);
__device__ void commit_selected_graveyard_exile_cost(
    const ActionState &state, const int *ability, const int *request);

// Per-ability permanent-lifetime use, checked before and committed after payment.
__device__ bool validate_exhaust_activation(const ActionState &state, int slot, const int *ability);
__device__ void commit_exhaust_activation(const ActionState &state, int slot, const int *ability);

// Independent eligibility only; complete cost still enforces pair distinctness.
__device__ bool validate_selected_tap_participant(const ActionState &state, int source,
    const int *ability, int slot, int incarnation, const int *request, int player,
    const int *payments);
