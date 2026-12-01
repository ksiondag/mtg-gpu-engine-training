// Table selections remain private handles; model features use printing-local ordinals.
extern "C" __global__ void policy_mode_menu(const int *headers, const int *stack, const int *modes,
    int mode_count, const signed char *eligible, int *all_meta, int *all_records, int *all_offers,
    int games) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    const int *header = headers + game * HEADER_WORDS;
    int *meta = all_meta + game * PM_WORDS;
    if (header[H_MODE] != M_TRIGGER_MODE || header[H_COMMAND] != header[H_COMMAND_COUNT] ||
        meta[PM_ERROR]) {
        return;
    }
    if (meta[PM_MODE] == PMODE_TRIGGER_MODE && meta[PM_STATUS] == 1 &&
        meta[PM_BOUNDARY_STEPS] == header[H_STEPS]) {
        return;
    }
    if (!header[H_STACK_COUNT]) {
        policy_fault(meta, 9004);
        return;
    }
    const int *frame = stack + (game * QUEUE + header[H_STACK_COUNT] - 1) * FRAME_WORDS;
    if (frame[FR_CONTROLLER] < 0 || frame[FR_CONTROLLER] >= PLAYER_COUNT) {
        policy_fault(meta, 9004);
        return;
    }
    int *offers = all_offers + game * POLICY_OFFERS * 3;
    int count = 0;
    for (int index = 0; index < mode_count; ++index) {
        int legal = eligible[game * mode_count + index];
        if (legal < 0) {
            // Unknown eligibility is not evidence that a printed mode is illegal.
            policy_fault(meta, 9008);
            return;
        }
        if (!legal) {
            continue;
        }
        if (count >= POLICY_OFFERS) {
            policy_fault(meta, 9003);
            return;
        }
        const int *mode = modes + index * SPELL_MODE_WORDS;
        int ordinal = 1;
        for (int prior = 0; prior < index; ++prior) {
            ordinal += modes[prior * SPELL_MODE_WORDS + SPELL_MODE_DEFINITION] ==
                       mode[SPELL_MODE_DEFINITION];
        }
        offers[count * 3] = PF_MODE;
        offers[count * 3 + 1] = mode[SPELL_MODE_SELECTION];
        offers[count * 3 + 2] = ordinal;
        ++count;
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
    record[4] = frame[FR_MODAL_PARENT];
    meta[PM_MODE] = PMODE_TRIGGER_MODE;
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

__device__ void policy_mode_select(int *header, const int *stack, const signed char *eligible,
    const int *modes, int mode_count, int *meta, const int *record, const int *handle,
    int *command) {
    if (!header[H_STACK_COUNT]) {
        policy_fault(meta, 9002);
        return;
    }
    const int *frame = stack + (header[H_STACK_COUNT] - 1) * FRAME_WORDS;
    for (int field = 0; field < 5; ++field) {
        int key = field == 0   ? FR_SOURCE
                  : field == 1 ? FR_INCARNATION
                  : field == 2 ? FR_INSTANCE
                  : field == 3 ? FR_CONTROLLER
                               : FR_MODAL_PARENT;
        if (frame[key] != record[field]) {
            policy_fault(meta, 9002);
            return;
        }
    }
    bool legal = false;
    for (int index = 0; index < mode_count; ++index) {
        const int *mode = modes + index * SPELL_MODE_WORDS;
        legal |= eligible[index] == 1 && mode[SPELL_MODE_SELECTION] == handle[3] &&
                 mode[SPELL_MODE_TRIGGER_PARENT] == record[4];
    }
    if (handle[2] != PF_MODE || !legal) {
        policy_fault(meta, 9002);
        return;
    }
    command[0] = CMD_TRIGGER_MODE;
    command[1] = handle[3];
    command[2] = meta[PM_ACTOR];
    command[3] = command[4] = 0;
    header[H_COMMAND] = 0;
    header[H_COMMAND_COUNT] = 1;
    meta[PM_STATUS] = 0;
    meta[PM_OFFER_COUNT] = 0;
    ++meta[PM_REQUEST];
    ++meta[PM_SEMANTIC_DECISIONS];
    ++meta[PM_COMPONENTS];
}
