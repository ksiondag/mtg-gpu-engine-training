// Borrowed counter service inputs; no persistent state or host execution.
struct CounterPlacementState {
    int *header;
    int *objects;
    int *stats;
    int *effects;
    ContinuousRulesView rules;
    int *logs;
    bool tracing;
};

__device__ bool place_effect_counter(const CounterPlacementState &state, int slot, int incarnation,
    int field, int amount, int instance, int group, bool commit = true);

__device__ bool replaced_counter_amount(int *header, const ContinuousRulesView &rules, int creature,
    int controller, int field, int requested, int &amount);

struct EffectState;
__device__ bool add_counter_to(
    const EffectState &state, int slot, int incarnation, int field, int amount);
