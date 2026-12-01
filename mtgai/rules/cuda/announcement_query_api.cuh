// Private query import: only main's kernel and announcement's maintained body
// depend on this signature. No new game layout or globally shared header member.
__device__ bool query_announcement_invoice(const ActionState &state, const int *request, int player,
    const int *payments, int payment_capacity, const int *observations, bool staged, int &error,
    int &mode, int *invoice);

__device__ bool query_mana_activation(const ActionState &state, const int *request, int player,
    const int *payments, int payment_capacity, const int *observations, int &error, int &mode,
    int *facts);

// Cost-only proposal probe; the caller must still certify a full announcement.
__device__ bool query_selected_discard_participant(const ActionState &state, int selected_discard,
    const int *request, int player, int &error, int &mode);

__device__ bool query_selected_tap_participant(const ActionState &state, int source,
    const int *ability, int slot, int incarnation, const int *request, int player,
    const int *payments, int payment_capacity, int &error, int &mode);

// Read-only complete CAST target-domain witness. frozen_roles are actual prior
// choices; selected_role optionally binds this query's candidate before filling
// remaining roles. Accepted requests contain only a full native-certified witness.
// Dependency on the shared native CAST-role prelude (owner integration788a5756).
// No spell-cost-specific target solver or CPU legality duplicate is maintained.
__device__ bool query_cast_target_completion(const ActionState &state, int *request, int player,
    const int *payments, int payment_capacity, const int *observations, bool staged,
    int frozen_roles, int selected_role, int selected_candidate, int &error, int &mode,
    int *invoice);

// Cost-only route compatibility uses the same maintained additional-cost guards.
__device__ bool preflight_behold(const ActionState &state, const int *card, const int *request,
    int player, ManaCostView &cost, int &events);
__device__ bool behold_survives_mana_plan(
    const ActionState &state, const int *request, const int *payments);
__device__ bool preflight_spell_sacrifice(const ActionState &state, const int *card,
    const int *request, int player, const int *payments, int &departures);

__device__ bool select_additional_spell_cost(
    const ActionState &state, const int *card, const int *request, ManaCostView &cost);

// Printed discard additional-cost shape; full native preflight retains authority.
__device__ int spell_selected_discard_cost(const int *card, int origin, int option);
