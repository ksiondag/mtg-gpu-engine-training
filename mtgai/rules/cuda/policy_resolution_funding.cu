// Select explicit funding contexts without host reads or hypothetical game state.
extern "C" __global__ void policy_resolution_funding_mask(const int *headers, const int *proposals,
    const int *native, int *selected, int *selected_native, int games, int count, int resolution) {
    int row = blockIdx.x * blockDim.x + threadIdx.x;
    if (row >= games * count) {
        return;
    }
    const int *h = headers + (row / count) * HEADER_WORDS;
    bool active = policy_resolution_cast_kind(h) == bool(resolution);
    for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
        selected[row * ANNOUNCEMENT_WORDS + word] =
            active ? proposals[row * ANNOUNCEMENT_WORDS + word] : 0;
    }
    // A zero proposal must never borrow a different context's positive result.
    for (int word = 0; word < 3; ++word) {
        selected_native[row * 3 + word] = active ? native[row * 3 + word] : 0;
    }
}

extern "C" __global__ void policy_resolution_funding_merge(const int *headers, int *witnesses,
    int *payments, int *rms, int *outcomes, int *admissions, const int *resolution_witnesses,
    const int *resolution_payments, const int *resolution_rms, const int *resolution_outcomes,
    const int *resolution_admissions, int games, int count) {
    int row = blockIdx.x * blockDim.x + threadIdx.x;
    if (row >= games * count ||
        !policy_resolution_cast_kind(headers + (row / count) * HEADER_WORDS)) {
        return;
    }
    for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
        witnesses[row * ANNOUNCEMENT_WORDS + word] =
            resolution_witnesses[row * ANNOUNCEMENT_WORDS + word];
    }
    for (int word = 0; word < BF_UNITS * PAYMENT_SOURCE_WORDS; ++word) {
        payments[row * BF_UNITS * PAYMENT_SOURCE_WORDS + word] =
            resolution_payments[row * BF_UNITS * PAYMENT_SOURCE_WORDS + word];
    }
    for (int word = 0; word < RESTRICTED_MANA_LOTS * RESTRICTED_SPEND_WORDS; ++word) {
        rms[row * RESTRICTED_MANA_LOTS * RESTRICTED_SPEND_WORDS + word] =
            resolution_rms[row * RESTRICTED_MANA_LOTS * RESTRICTED_SPEND_WORDS + word];
    }
    for (int word = 0; word < 3; ++word) {
        outcomes[row * 3 + word] = resolution_outcomes[row * 3 + word];
    }
    admissions[row] = resolution_admissions[row];
}
