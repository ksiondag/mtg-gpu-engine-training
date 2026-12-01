// The kernel's look-command entry point; main and look are its consumers.
// effect_look_one remains in the existing executor API.
__device__ bool apply_look_choice(const EffectState &state, const int *command);
