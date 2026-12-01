// Advance-only optional diagnostics. No observation can fail a native game.
struct ManaObservationView {
    int *arena;
    int capacity;
};

__device__ void observe_mana(const ManaObservationView &observer, const int *header, int kind,
    int player, int source, int incarnation, int definition, int ability, int color,
    int restriction, int amount, int reason, int instance, int physical_kind = MPK_UNKNOWN,
    int printed_definition = -1);
__device__ int mana_observation_physical_kind(const int *object);

struct DiscardPlan {
    int slot;
    int definition;
    int creature;
    bool observed;
};

// Shared rule-owned announcement, payment and public-disclosure boundary.
// No decision-provider flag can classify an ability as mana or invent a cost.
struct ActionState {
    int *header;
    int *objects;
    int *subscriptions;
    int *events;
    int *stack;
    int *mana;
    int *stats;
    int *combat;
    int *turn_objects;
    const int *definitions;
    int definition_count;
    const int *activations;
    int activation_count;
    const int *spell_modes;
    int spell_mode_count;
    const int *templates;
    int template_count;
    int slots;
    int *logs;
    bool tracing;
    const int *draw_observations;
    int *snapshot;
    const SourceInfoState *source_info;
    int *look_known;
    int *look_history;
    int *look_state;
    const int *look_observations;
    int *choice_options;
    const int *public_move_observations;
    PublicColorView colors;
    int *restricted_mana;
    const int *restricted_spends;
    int restricted_spend_capacity;
    const int *search_observations;
    const int *search_definitions;
    int search_definition_count;
    int search_observation_capacity;
    int *spell_copy_snapshots;
    int *effects;
    int *library_positions;
    int library_position_banks;
    const int *programs;
    ManaObservationView mana_observer = {};
};
