// Read-only target eligibility service. Borrowed views add no persistent state.
struct StackTargetView {
    const int *header;
    const int *frames;
    const int *combat;
    const int *turn_objects;
};

__device__ int target_profile(int filter);
__device__ bool optional_target(int filter);
__device__ bool stack_spell_profile(int filter);
__device__ bool no_target_selected(const int *frame);
__device__ int target_player(int selection);
__device__ bool target_lifetime_matches(
    const int *objects, int selection, int incarnation, int slots);
__device__ int stack_instance_index(const int *stack, int count, int instance);
__device__ int target_spell_index(
    const int *header, const int *stack, const int *item, int source, int incarnation);
__device__ int legal_target(const int *item, const int *objects, int slot, int slots,
    const int *stats = nullptr, const PublicCardTypesView &definitions = {nullptr, 0},
    const StackTargetView &stack = {nullptr, nullptr, nullptr, nullptr});

__device__ void target_role_frame(const int *frame, int role, int *borrowed);
__device__ int pending_target_role(const int *frame);

__device__ int target_role_word(const int *frame, int role, int field);
__device__ int announcement_target_word(int role, bool incarnation);
__device__ int spell_mode_target_filter(const int *mode, int role);
__device__ void select_target_role(int *frame, int role);

__device__ int target_set_type(int group);
__device__ bool target_set_pending(const int *frame);
__device__ int legal_card_type_target(const int *frame, int group, const int *objects, int slot,
    int slots, const int *stats, const PublicCardTypesView &definitions, bool selecting);
