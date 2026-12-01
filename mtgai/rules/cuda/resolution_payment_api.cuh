// Read-only preflight and actual command share one maintained validation body.
struct UnlessPaymentPlan {
    int index;
    int events;
    const int *request;
    bool discard;
    DiscardPlan discard_plan;
    int sacrifice_start;
    int sacrifice_count;
};

__device__ bool preflight_optional_mana_payment(const ActionState &state, const int *command,
    const int *requests, const int *payments, int payment_capacity, const int *&request,
    int &events);
__device__ bool preflight_unless_payment(const ActionState &state, const int *command,
    const int *requests, const int *payments, int payment_capacity, UnlessPaymentPlan &plan);
__device__ bool capture_mana_consumption(
    const ActionState &state, int player, const ManaUseView &use, int *facts);
__device__ bool pending_resolution_mana_payment(
    const ActionState &state, int &player, int &source, int &incarnation, int &instance);

__device__ bool preflight_unless_sacrifice_member(
    const ActionState &state, const int *row, int player);
