// Look borrows library positioning from main. No state or alternate body.
__device__ void remove_library_top(
    const int *objects, int *turn_objects, int slots, int player, int removed);
// The ordinary graveyard characteristic query, owned by target.cuh.
__device__ int graveyard_card_mana_value(
    const int *object, const int *stats, const PublicCardTypesView &definitions);
