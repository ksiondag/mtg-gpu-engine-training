struct ActionState;
struct EffectState;
__device__ bool schedule_zone_returns(const ActionState &state);
__device__ void process_zone_returns(const ActionState &state);
__device__ bool effect_exile_target_until_source_leaves(const EffectState &state);

// Shared movement ABI. Borrowed arrays; no new per-game persistent storage.
__device__ int zone_movement_destination(
    int *header, const int *object, int destination, const SourceInfoState *world);
__device__ bool validate_zone_movement(
    int *header, const int *object, int destination, const SourceInfoState *world);
__device__ bool capture_zone_movement(int *header, int *event, const int *object, int slot,
    int destination, int group, const SourceInfoState *world);
__device__ void commit_zone_movement(
    int *header, int *objects, const int *event, int *logs, bool tracing, int tapped_on_entry = 0);
__device__ void move_object(int *header, int *objects, int *events, int slot, int destination,
    int group, int *logs, bool tracing, const SourceInfoState *source_info = nullptr,
    bool preserve_captured = false, int tapped_on_entry = 0);

__device__ void commit_sacrifice(int *header, int *objects, int *events, int slot, int player,
    int ability, int instance, int *logs, bool tracing, const SourceInfoState *source_info);
