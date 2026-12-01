// CR704.5j choices belong to stabilization, not spell targeting or entry legality.
__device__ bool prepare_legend_state_actions(const ActionState &state);
__device__ void apply_legend_keep_choice(const ActionState &state, const int *command);
