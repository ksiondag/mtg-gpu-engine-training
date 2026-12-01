// Copy service exports: consumed only by main, executor and the private copy object.
// Borrowed views preserve the same state/command ABI and maintained rule bodies.
__device__ int available_spell_copy_snapshot(const ActionState &state, int rank);
__device__ void capture_spell_copy_snapshot(
    const ActionState &state, int index, int trigger_instance, int original_instance);
__device__ void preserve_departing_spell(
    const SourceInfoState &source_info, int *snapshots, const int *frame);
__device__ bool effect_register_next_spell_copy(const EffectState &state, int program, int ability);
__device__ bool effect_copy_event_spell(const EffectState &state, int repeated);
__device__ void apply_spell_copy_target_answer(const ActionState &state, const int *command);
