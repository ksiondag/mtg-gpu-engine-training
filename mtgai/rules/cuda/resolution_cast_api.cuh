// Actual typed resolution window, shared with ordinary announcement admission.
// The caller never substitutes priority, source zone or a prospective stack row.
__device__ bool pending_resolution_cast(const ActionState &state, int player);
__device__ bool resolution_cast_permitted(const ActionState &state, const int *request, int player);

// Private planning transports. A positive production row is not an ACTIVATE
// command or an affordability certificate; ordinary CAST still proves the plan.
__device__ void query_resolution_resources(const ActionState &state, int *requests, int *players,
    int *outcomes, int *facts, int *summary, int capacity);
__device__ bool query_resolution_cost_route(const ActionState &state, const int *proposal,
    const int *route, int player, int &error, int &mode);

// Rule-neutral producer core; its caller certifies the actual resolution window.
__device__ void query_resolution_resources_for_player(const ActionState &state, int *requests,
    int *players, int *outcomes, int *facts, int *summary, int capacity, int player);
