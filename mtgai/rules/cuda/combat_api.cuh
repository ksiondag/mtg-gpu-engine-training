// Ephemeral public rules view: no new per-game type/defender array.
struct CombatDefinitions {
    const int *rows;
    int count;
};

__device__ void refresh_combat_membership(
    int *header, const int *objects, int *combat, int slots, const CombatDefinitions &definitions);

// Combat service boundary. All arguments refer to the current game's state.
// Declarations are shared by the combined source and both development objects.
__device__ bool action_permitted(const int *effects, int *header, const int *objects,
    const int *stats, const int *stack, const int *subscriptions, int player, int action,
    int slots);
__device__ void refresh_permissions(const int *effects, int *header, const int *objects,
    const int *stats, const int *stack, const int *subscriptions, int *permissions, int slots);
__device__ int select_damage_step(int *header, int *objects, int *stats, int *effects, int *combat,
    int slots, const int *subscriptions, const PublicCardTypesView &definitions);
__device__ void declare_attackers(const int *effects, int *header, int *objects, int *stats,
    int *combat, const int *declarations, const int *command, int *events, int slots, int *logs,
    bool tracing, const CombatDefinitions &definitions, const int *subscriptions,
    const int *look_history, const int *look_known, int *turn_objects);
__device__ void declare_blockers(int *header, int *objects, int *stats, int *combat,
    const int *declarations, const int *command, int *events, int slots, int *logs, bool tracing,
    const CombatDefinitions &definitions);
__device__ void combat_damage(int *header, int *objects, int *stats, int *effects, int *combat,
    int *events, int slots, int *logs, bool tracing, const int *subscriptions,
    const PublicCardTypesView &definitions);

__device__ void assign_combat_damage(int *header, const int *objects, const int *stats,
    const int *declarations, const int *command, int *events, int slots, int *logs, bool tracing);
