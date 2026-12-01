// Current APNAP orderer chooses stable pending rows certified by native rules.
extern "C" __global__ void policy_order_menu(const int *headers, const int *pending,
    const bool *eligible, int *all_meta, int *all_offers, int games) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    const int *header = headers + game * HEADER_WORDS;
    int *meta = all_meta + game * PM_WORDS;
    if (header[H_MODE] != M_ORDER || header[H_COMMAND] != header[H_COMMAND_COUNT] ||
        meta[PM_ERROR]) {
        return;
    }
    if (meta[PM_MODE] == PMODE_TRIGGER_ORDER && meta[PM_STATUS] == 1 &&
        meta[PM_BOUNDARY_STEPS] == header[H_STEPS]) {
        return;
    }
    int *offers = all_offers + game * POLICY_OFFERS * 3;
    int count = 0;
    for (int index = 0; index < QUEUE; ++index) {
        if (eligible[game * QUEUE + index]) {
            offers[count * 3] = PF_ORDER;
            offers[count * 3 + 1] = index;
            offers[count * 3 + 2] = pending[(game * QUEUE + index) * FRAME_WORDS + FR_INSTANCE];
            ++count;
        }
    }
    if (!count || header[H_ORDER_PLAYER] < 0 || header[H_ORDER_PLAYER] >= PLAYER_COUNT) {
        policy_fault(meta, 9004);
        return;
    }
    meta[PM_MODE] = PMODE_TRIGGER_ORDER;
    meta[PM_ACTOR] = header[H_ORDER_PLAYER];
    meta[PM_COUNT] = header[H_PLACEMENT_WAVE];
    meta[PM_KIND] = 0;
    meta[PM_STATUS] = 1;
    meta[PM_OFFER_COUNT] = count;
    meta[PM_TURN] = header[H_TURN];
    meta[PM_STEP] = header[H_TURN_STEP];
    meta[PM_BOUNDARY_STEPS] = header[H_STEPS];
    ++meta[PM_REQUEST];
    ++meta[PM_DECISION_ID];
}

__device__ void policy_order_select(int *header, const int *pending, const bool *eligible,
    int *meta, const int *handle, int *command) {
    int index = handle[3];
    if (handle[2] != PF_ORDER || index < 0 || index >= QUEUE || !eligible[index] ||
        meta[PM_ACTOR] != header[H_ORDER_PLAYER] || meta[PM_COUNT] != header[H_PLACEMENT_WAVE]) {
        policy_fault(meta, 9002);
        return;
    }
    const int *frame = pending + index * FRAME_WORDS;
    if (!frame[FR_VALID] || frame[FR_CONTROLLER] != meta[PM_ACTOR] ||
        frame[FR_INSTANCE] != handle[4]) {
        policy_fault(meta, 9002);
        return;
    }
    command[0] = CMD_ORDER;
    command[ORDER_CMD_PENDING_INDEX] = index;
    command[ORDER_CMD_PLAYER] = meta[PM_ACTOR];
    command[3] = command[4] = 0;
    header[H_COMMAND] = 0;
    header[H_COMMAND_COUNT] = 1;
    meta[PM_STATUS] = 0;
    meta[PM_OFFER_COUNT] = 0;
    ++meta[PM_REQUEST];
    ++meta[PM_SEMANTIC_DECISIONS];
    ++meta[PM_COMPONENTS];
}
