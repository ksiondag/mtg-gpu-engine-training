__device__ bool create_token_copies(const ActionState &state, int player, int controller,
    int keywords, int program, int instance, int *effects);
// Private token-creation boundary; borrowed state and optional incarnation-bound grant.
// Defaults are declared here once for main callers and the separate service.
__device__ bool create_tokens(const ActionState &state, int definition_id, int count,
    int controller, int instance, bool forced_tapped = false, int *effects = nullptr,
    int keywords_until_end = 0);

__device__ bool create_source_token_copy(const ActionState &state, int source, int incarnation,
    int controller, int instance, int *effects, int keywords = 0, int delayed_program = -1,
    int delayed_ability = 0);
__device__ bool refresh_expired_copy_layers(const ActionState &state);
__device__ bool copy_permanent_until_end(
    const ActionState &state, int source, int incarnation, int target, int target_incarnation);

__device__ void register_delayed_next_end(const ActionState &state, int source, int incarnation,
    int controller, int recipient, int recipient_incarnation, int program, int ability);
