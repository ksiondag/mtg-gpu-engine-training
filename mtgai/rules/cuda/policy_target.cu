// Native placement already computed these options with the shared target rules.
// This adapter only projects a choice and submits its ordinary TARGET command.
extern "C" __global__ void policy_target_menu(const int *headers, const int *objects,
    const int *stack, const int *options, int *all_meta, int *all_records, int *all_offers,
    int games, int slots) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    const int *header = headers + game * HEADER_WORDS;
    int *meta = all_meta + game * PM_WORDS;
    if (header[H_MODE] != M_TARGET || header[H_COMMAND] != header[H_COMMAND_COUNT] ||
        meta[PM_ERROR]) {
        return;
    }
    if (!header[H_STACK_COUNT]) {
        policy_fault(meta, 9004);
        return;
    }
    // Projection bounds physical slots to160, leaving room for NONE/two players.
    if (slots > POLICY_PHYSICAL_SLOTS) {
        policy_fault(meta, 9008);
        return;
    }
    if (meta[PM_MODE] == PMODE_TRIGGER_TARGET && meta[PM_STATUS] == 1 &&
        meta[PM_BOUNDARY_STEPS] == header[H_STEPS]) {
        return;
    }
    const int *frame = stack + (game * QUEUE + header[H_STACK_COUNT] - 1) * FRAME_WORDS;
    if (frame[FR_CONTROLLER] < 0 || frame[FR_CONTROLLER] >= PLAYER_COUNT) {
        policy_fault(meta, 9004);
        return;
    }
    const int *legal = options + game * slots;
    int *offers = all_offers + game * POLICY_OFFERS * 3;
    int count = 0;
    if (legal[0] & TARGET_OPTION_NONE) {
        if (count >= POLICY_OFFERS) {
            policy_fault(meta, 9008);
            return;
        }
        offers[count * 3] = PF_DECLINE;
        offers[count * 3 + 1] = offers[count * 3 + 2] = 0;
        ++count;
    }
    for (int slot = 1; slot < slots; ++slot) {
        if (legal[slot] == 1) {
            if (count >= POLICY_OFFERS) {
                policy_fault(meta, 9008);
                return;
            }
            offers[count * 3] = PF_TARGET;
            offers[count * 3 + 1] = slot;
            offers[count * 3 + 2] =
                objects[((long long)game * slots + slot) * OBJECT_WORDS + F_INCARNATION];
            ++count;
        }
    }
    for (int player = 0; player < PLAYER_COUNT; ++player) {
        if (legal[0] & (TARGET_OPTION_PLAYER0 << player)) {
            if (count >= POLICY_OFFERS) {
                policy_fault(meta, 9008);
                return;
            }
            offers[count * 3] = PF_TARGET;
            offers[count * 3 + 1] = TARGET_SELECTION_PLAYER0 - player;
            offers[count * 3 + 2] = 0;
            ++count;
        }
    }
    if (!count) {
        policy_fault(meta, 9005);
        return;
    }
    int *record = all_records + game * POLICY_RECORD_WORDS;
    record[0] = frame[FR_SOURCE];
    record[1] = frame[FR_INCARNATION];
    record[2] = frame[FR_INSTANCE];
    record[3] = frame[FR_CONTROLLER];
    meta[PM_MODE] = PMODE_TRIGGER_TARGET;
    meta[PM_ACTOR] = frame[FR_CONTROLLER];
    meta[PM_CURSOR] = frame[FR_SOURCE];
    meta[PM_KIND] = 0;
    meta[PM_STATUS] = 1;
    meta[PM_OFFER_COUNT] = count;
    meta[PM_TURN] = header[H_TURN];
    meta[PM_STEP] = header[H_TURN_STEP];
    meta[PM_BOUNDARY_STEPS] = header[H_STEPS];
    ++meta[PM_REQUEST];
    ++meta[PM_DECISION_ID];
}

__device__ void policy_target_select(int *header, const int *objects, const int *stack,
    const int *options, int *meta, const int *record, const int *handle, int *command, int slots) {
    if (!header[H_STACK_COUNT]) {
        policy_fault(meta, 9002);
        return;
    }
    const int *frame = stack + (header[H_STACK_COUNT] - 1) * FRAME_WORDS;
    if (frame[FR_SOURCE] != record[0] || frame[FR_INCARNATION] != record[1] ||
        frame[FR_INSTANCE] != record[2] || frame[FR_CONTROLLER] != record[3]) {
        policy_fault(meta, 9002);
        return;
    }
    int family = handle[2], target = handle[3], incarnation = handle[4];
    bool none = family == PF_DECLINE && target == 0 && incarnation == 0 &&
                (options[0] & TARGET_OPTION_NONE);
    int player = target == TARGET_SELECTION_PLAYER0   ? 0
                 : target == TARGET_SELECTION_PLAYER1 ? 1
                                                      : -1;
    bool selected_player =
        player >= 0 && !incarnation && (options[0] & (TARGET_OPTION_PLAYER0 << player));
    bool selected_object = target > 0 && target < slots && options[target] == 1 &&
                           objects[target * OBJECT_WORDS + F_INCARNATION] == incarnation;
    if (!none && (family != PF_TARGET || (!selected_player && !selected_object))) {
        policy_fault(meta, 9002);
        return;
    }
    command[0] = CMD_TARGET;
    command[TARGET_CMD_SLOT] = none ? 0 : target;
    command[TARGET_CMD_INCARNATION] = incarnation;
    command[TARGET_CMD_PLAYER] = meta[PM_ACTOR];
    command[4] = 0;
    header[H_COMMAND] = 0;
    header[H_COMMAND_COUNT] = 1;
    meta[PM_STATUS] = 0;
    meta[PM_OFFER_COUNT] = 0;
    ++meta[PM_REQUEST];
    ++meta[PM_SEMANTIC_DECISIONS];
    ++meta[PM_COMPONENTS];
}
