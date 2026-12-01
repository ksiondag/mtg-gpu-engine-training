// Current public types for the same object lifetime; no target eligibility.
__device__ int current_public_card_types(
    const int *object, const int *stats, const PublicCardTypesView &definitions);
__device__ int public_card_types_with_search_metadata(const ActionState &state, int slot);
// Borrowed helpers used by the separately compiled resolution-information service.
__device__ int *effect_frame(const EffectState &state);
__device__ bool draw_card_for(const ActionState &state, int player, int continuation);
