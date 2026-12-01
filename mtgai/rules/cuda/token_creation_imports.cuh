// Private import of the existing main-owned until-end-of-turn effect writer.
__device__ bool write_until_end_effect(int *header, int *effects, int target, int incarnation,
    int kind, int power, int toughness, int keywords);

__device__ void initialize_printed_characteristics(
    const ActionState &state, int slot, const int *definition);
