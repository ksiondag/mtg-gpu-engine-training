// Explicit characteristic service interface; no implementation or extra state.
// Ephemeral view of the current game's active rule registry. Continuous grants
// query live source/recipient characteristics; they never become printed bits.
struct ContinuousRulesView {
    const int *effects;
    const int *objects;
    const int *subscriptions;
    int count;
    int slots;
    const int *stats;
    int active_player = -1;
    PublicCardTypesView definitions = {nullptr, 0};
};

__device__ int current_zone_card_threshold(
    const ContinuousRulesView &view, int controller, int zone, int minimum);

__device__ bool recalculate_stats(int *header, int *objects, int *stats, int *effects, int slots,
    const int *subscriptions, bool verify_observed, const PublicCardTypesView &definitions);

__device__ int current_keyword_mask(const int *stats, const int *effects, int slot, int incarnation,
    const ContinuousRulesView &view);
__device__ bool current_power_toughness(int *header, const int *objects, const int *stats,
    const int *effects, int slot, const ContinuousRulesView &view, long long &power,
    long long &toughness);

// The historical observed flag is the base fact. Temporary keyword grants
// establish current protection without overwriting that rooted observation.
__device__ inline int current_indestructible(const int *stats) {
    if (current_keywords_known(stats) && (stats[STAT_KEYWORDS] & KW_INDESTRUCTIBLE)) {
        return 1;
    }
    return stats[STAT_ABILITY_LOSS_TIMESTAMP] > 0 ? 0 : stats[STAT_INDESTRUCTIBLE];
}
