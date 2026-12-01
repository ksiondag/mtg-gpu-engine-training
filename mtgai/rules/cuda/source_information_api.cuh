struct ActionState;
__device__ const int *lookup_activated_ability(
    const ActionState &state, int recipient, int ability, int player, int &error);
__device__ const int *resolve_activated_ability(
    const ActionState &state, int recipient, int ability, int player);

// ABI shared by the main and source-information development objects.
struct SourceInfoState {
    int *header;
    const int *objects;
    const int *stats;
    const int *subscriptions;
    const int *pending;
    const int *stack;
    const int *requirements;
    int program_count;
    int *facts;
    const int *effects;
    int slots;
    const int *definitions;
    int definition_count;
    // Ephemeral preflight reference; no frame or LKI row is published yet.
    int prospective_source;
    int prospective_incarnation;
    int prospective_program;
    const int *turn_objects;
    PublicColorView colors;
    const int *search_definitions = nullptr;
    int search_definition_count = 0;
};

__device__ int required_departure_facts(const SourceInfoState &state, int slot);
__device__ bool preflight_source_fact_space(const SourceInfoState &state, int needed);
__device__ bool retain_departing_source(
    const SourceInfoState &state, int slot, bool preserve_captured = false);
__device__ bool read_source_information(
    const SourceInfoState &state, int slot, int incarnation, int slots, int property, int &value);

__device__ int source_condition_matches(const SourceInfoState &state, int kind, int minimum,
    int source, int incarnation, int controller);

struct ListenerSource {
    int slot;
    int incarnation;
    int controller;
    bool active;
    bool enabled;
    bool known;
};

__device__ ListenerSource listener_source(
    const int *subscription, const int *event, const int *objects, int slots);
__device__ int matches(const int *subscription, const int *event, const int *objects, int slots,
    const int *header, const ListenerSource &source, const SourceInfoState &source_info);
