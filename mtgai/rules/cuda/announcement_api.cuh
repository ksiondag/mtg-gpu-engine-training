// Borrowed announcement transaction types and exact helper imports.
struct ManaCostView {
    int generic;
    const int *colored;
    int hybrid_mask;
    int hybrid_count;
};

struct ManaUseView {
    bool spell;
    int origin;
    int types;

    // Require every caller to supply type knowledge explicitly. Zero is a known
    // noncreature mask; -1 is the intentionally unavailable context.
    __device__ ManaUseView(bool is_spell, int source_zone, int card_types)
        : spell(is_spell), origin(source_zone), types(card_types) {
    }
};

__device__ ManaCostView ability_mana_cost(const int *ability);
__device__ bool announce_action(const ActionState &state, const int *request, int player,
    const int *payments, int payment_capacity, const int *observations, bool staged = false);
__device__ void complete_announcement(const ActionState &state, const int *request, int player,
    int transaction, const int *payments, int capacity);
__device__ void select_announcement(
    const ActionState &state, const int *request, int player, int transaction);
__device__ void bind_source_abilities(const ActionState &state, int slot);
__device__ bool can_record_noncreature_cast(int *header, int player);
__device__ ManaCostView card_mana_cost(const int *card);
__device__ void commit_loyalty_activation(
    const ActionState &state, int slot, int player, const int *ability, int chosen_x);
__device__ void commit_payment(const ActionState &state, const int *request, int player,
    const int *payments, int slot, int incarnation = -1, int instance = 0);
__device__ void consume_prepared_permission(const ActionState &state, int source, int incarnation);
__device__ void copy_restricted_mana(const int *source, int *destination);
__device__ void initialize_printed_characteristics(
    const ActionState &state, int slot, const int *definition);
__device__ int prepared_source(const int *objects, const int *turn_objects, int slot, int slots);
__device__ void publish_targeting(const ActionState &state, const int *frame);
__device__ int *push_action_frame(const ActionState &state, const int *request, int player,
    int slot, int program, int target_filter, bool spell, int related_instance);
__device__ int record_cast_ordinal(int *header, int player, int creature);
__device__ bool select_spell_mode(const ActionState &state, int definition, int selection,
    int &program, int &target_filter, int &secondary_target_filter, int &targets_distinct,
    int &selected_modes);
__device__ bool total_spell_mana_cost(
    const ActionState &state, const int *card, int player, ManaCostView &cost);
__device__ bool validate_action_target(
    const ActionState &state, const int *request, int player, int filter, int &related_instance);
__device__ bool validate_loyalty_activation(
    const ActionState &state, int slot, int player, const int *ability, int chosen_x);
__device__ bool validate_payment(const ActionState &state, const int *request, int player,
    const int *payments, int capacity, const ManaCostView &cost, int &events,
    int *planned_departures = nullptr, ManaUseView use = {false, -1, -1});

// Read-only authoritative preflight. Returns the actual wait/error classification;
// a disclosure/entry choice wait is not acceptance. No live envelope is modified.
__device__ bool query_announcement(const ActionState &state, const int *request, int player,
    const int *payments, int payment_capacity, const int *observations, bool staged, int &error,
    int &mode);
