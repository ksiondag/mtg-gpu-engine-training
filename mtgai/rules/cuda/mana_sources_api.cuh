// Immediate mana and payment share one rule-owned color resolver.
struct ManaSourceActivation {
    int color;
    int amount;
    int events;
    int departure_facts;
    int restriction;
    int red_bonus;
};

__device__ bool mana_source_color(
    const ActionState &state, int slot, const int *rule, int choice, int &color);
__device__ bool prepare_mana_source(const ActionState &state, int slot, int incarnation,
    int ability, int player, int choice, ManaSourceActivation &output, bool defer_color = false);
__device__ void begin_pending_mana(
    const ActionState &state, const int *request, int player, int transaction);
__device__ void apply_mana_color_answer(const ActionState &state, const int *command);
__device__ void commit_mana_source(const ActionState &state, int slot, const int *rule, int color,
    int player, int amount, int red_bonus);
__device__ bool mana_source_amount(
    const ActionState &state, const int *rule, int player, int &amount);

__device__ bool validate_mana_source_pool(
    const ActionState &state, int player, int color, int amount, int red_bonus);

// Existing maintained source/cost/event helpers remain main-owned.
__device__ const int *activated_ability(const ActionState &state, int definition, int ability);
__device__ bool validate_source_tap_eligibility(
    const ActionState &state, int slot, int incarnation, int player);
__device__ void commit_source_tap(const ActionState &state, int slot, int player);
__device__ void turn_event(
    int *header, int *events, int kind, int slot, int incarnation, int controller, int creature);
__device__ bool add_restricted_mana(
    int *header, int *lots, int player, int color, int restriction, int amount);
