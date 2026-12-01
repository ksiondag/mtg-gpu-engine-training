// Live player rules borrow the current world; no derived per-object flags.
__device__ int player_draw_step_skipped(const int *effects, int *header, const int *objects,
    const int *subscriptions, int slots, int player);
__device__ int player_maximum_hand_size(const int *effects, int *header, const int *objects,
    const int *subscriptions, int slots, int player);
__device__ int player_graveyard_exiled(const SourceInfoState &world, const int *object);
__device__ bool begin_resolution_choice(
    const ActionState &state, int kind, int player, int frame, int subject, int incarnation);
__device__ void finish_resolution_choice(int *header);

__device__ int opponent_creature_death_exiled(const SourceInfoState &world, const int *object);
