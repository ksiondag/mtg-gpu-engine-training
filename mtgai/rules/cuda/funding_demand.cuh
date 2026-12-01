// Private funding-mask schedule. Only listed native-admitted physical-cost
// proposals and emitted resource rows may be read from the current mask bank.
// Public dense20/21 masks retain their fully initialized neutral-row contract.
enum PolicyFundingDemand { PMFD_COUNT = 0, PMFD_RESOURCES = 1, PMFD_FIRST = 2 };

__device__ void prepare_funding_demand(const int *proposals, const int *native, const int *contexts,
    const int *summary, int count, int capacity, int *demand) {
    demand[PMFD_COUNT] = 0;
    demand[PMFD_RESOURCES] = 0;
    int resources = summary[0];
    if (summary[1] || resources < 0 || resources > capacity) {
        // The unchanged allocator reads the original summary and reports its
        // resource-view incompleteness before it can read a compatibility byte.
        return;
    }
    demand[PMFD_RESOURCES] = resources;
    for (int item = 0; item < count; ++item) {
        const int *proposal = proposals + (long long)item * ANNOUNCEMENT_WORDS;
        if (native[item * 3] && contexts[item * 3] &&
            (proposal[ANN_KIND] == ANN_KIND_ACTIVATE ||
                (proposal[ANN_KIND] == ANN_KIND_CAST &&
                    (proposal[ANN_BEHOLD_SLOT] || proposal[ANN_SACRIFICE_SLOT] ||
                        proposal[ANN_DISCARD_SLOT])))) {
            demand[PMFD_FIRST + demand[PMFD_COUNT]++] = item;
        }
    }
}

__device__ int funding_demand_pairs(const int *demand, int count, int capacity) {
    int selected = demand[PMFD_COUNT], resources = demand[PMFD_RESOURCES];
    if (selected < 0 || selected > count || resources < 0 || resources > capacity) {
        return -1;
    }
    for (int item = 0; item < selected; ++item) {
        int proposal = demand[PMFD_FIRST + item];
        if (proposal < 0 || proposal >= count) {
            return -1;
        }
    }
    return selected * resources;
}
