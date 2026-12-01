// A prefix denotes one whole native group choice, not intermediate zone changes.
__device__ bool policy_surveil_lease(const int *header, const int *objects, const int *look,
    const int *stack, const int *record, int slots) {
    if (!header[H_STACK_COUNT] || !look[LS_ACTIVE] || look[LS_KIND] != LOOK_SURVEIL ||
        look[LS_AMOUNT] < 1 || look[LS_AMOUNT] > 2 || record[LP_INSTANCE] != look[LS_INSTANCE] ||
        record[LP_PLAYER] != look[LS_PLAYER] || record[LP_KIND] != look[LS_KIND] ||
        record[LP_AMOUNT] != look[LS_AMOUNT]) {
        return false;
    }
    const int *frame = stack + (header[H_STACK_COUNT] - 1) * FRAME_WORDS;
    if (frame[FR_INSTANCE] != record[LP_INSTANCE] || frame[FR_SOURCE] != record[LP_SOURCE] ||
        frame[FR_INCARNATION] != record[LP_SOURCE_INCARNATION]) {
        return false;
    }
    for (int index = 0; index < record[LP_AMOUNT]; ++index) {
        int slot = record[LP_FIRST + index * 2],
            incarnation = record[LP_FIRST_INCARNATION + index * 2];
        int top = index ? LS_SECOND_TOP : LS_TOP;
        if (slot <= 0 || slot >= slots || slot != look[top] || incarnation != look[top + 1] ||
            objects[slot * OBJECT_WORDS + F_INCARNATION] != incarnation ||
            objects[slot * OBJECT_WORDS + F_ZONE] != Z_LIBRARY ||
            objects[slot * OBJECT_WORDS + F_OWNER] != record[LP_PLAYER] ||
            objects[slot * OBJECT_WORDS + F_DEFINITION] <= 0) {
            return false;
        }
    }
    return true;
}

__device__ bool policy_surveil_completion(
    const int *outcomes, const int *record, int proposed_index, int destination) {
    for (int variant = 0; variant < POLICY_LOOK_VARIANTS; ++variant) {
        if (!outcomes[variant * 3]) {
            continue;
        }
        int mask = variant < 2 ? 0 : variant - 1;
        bool matches = true;
        for (int index = 0; index < record[LP_AMOUNT]; ++index) {
            int chosen =
                index == proposed_index ? destination : record[LP_FIRST_DESTINATION + index];
            matches &= chosen < 0 || chosen == ((mask >> index) & 1);
        }
        if (matches) {
            return true;
        }
    }
    return false;
}

__device__ void policy_surveil_offers(
    int *meta, const int *record, const int *outcomes, int *offers) {
    int cursor = meta[PM_CURSOR], amount = record[LP_AMOUNT], count = 0;
    if (cursor < amount) {
        for (int destination = 0; destination < 2; ++destination) {
            if (policy_surveil_completion(outcomes, record, cursor, destination)) {
                offers[count * 3] = destination ? PF_GRAVE : PF_TOP;
                offers[count * 3 + 1] = record[LP_FIRST + cursor * 2];
                offers[count * 3 + 2] = record[LP_FIRST_INCARNATION + cursor * 2];
                ++count;
            }
        }
    } else {
        // Both cards stay; select their actual top order, once. Other destination
        // combinations have no meaningless order-selection component.
        for (int reverse = 0; reverse < 2; ++reverse) {
            if (outcomes[reverse * 3]) {
                offers[count * 3] = PF_TOP;
                offers[count * 3 + 1] = record[LP_FIRST + reverse * 2];
                offers[count * 3 + 2] = record[LP_FIRST_INCARNATION + reverse * 2];
                ++count;
            }
        }
    }
    meta[PM_OFFER_COUNT] = count;
    meta[PM_STATUS] = 1;
    if (!count) {
        policy_fault(meta, 9005);
    }
}

extern "C" __global__ void policy_surveil_menu(const int *headers, const int *all_objects,
    const int *all_look, const int *all_stack, const int *all_outcomes, int *all_meta,
    int *all_records, int *all_offers, int games, int slots) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    const int *header = headers + game * HEADER_WORDS;
    const int *look = all_look + game * LOOK_STATE_WORDS;
    int *meta = all_meta + game * PM_WORDS;
    if (header[H_MODE] != M_LOOK_CHOICE || look[LS_KIND] != LOOK_SURVEIL ||
        header[H_COMMAND] != header[H_COMMAND_COUNT] || meta[PM_ERROR]) {
        return;
    }
    const int *objects = all_objects + (long long)game * slots * OBJECT_WORDS;
    const int *stack = all_stack + game * QUEUE * FRAME_WORDS;
    const int *outcomes = all_outcomes + game * POLICY_LOOK_VARIANTS * 3;
    int *record = all_records + game * POLICY_RECORD_WORDS;
    if (look[LS_PLAYER] < 0 || look[LS_PLAYER] >= PLAYER_COUNT || !header[H_STACK_COUNT] ||
        (header[H_VIEWER] >= 0 && header[H_VIEWER] != look[LS_PLAYER]) || look[LS_AMOUNT] < 1 ||
        look[LS_AMOUNT] > 2 ||
        (look[LS_READY] & ((1 << look[LS_AMOUNT]) - 1)) != ((1 << look[LS_AMOUNT]) - 1)) {
        policy_fault(meta, 9008);
        return;
    }
    for (int variant = 0; variant < POLICY_LOOK_VARIANTS; ++variant) {
        if ((outcomes[variant * 3 + 1] && outcomes[variant * 3 + 1] != ERR_COMMAND) ||
            outcomes[variant * 3 + 2] == M_LOOK_OBSERVATION) {
            policy_fault(meta, 9008);
            return;
        }
    }
    if (meta[PM_KIND] != POLICY_LOOK_KIND) {
        const int *frame = stack + (header[H_STACK_COUNT] - 1) * FRAME_WORDS;
        record[LP_SOURCE] = frame[FR_SOURCE];
        record[LP_SOURCE_INCARNATION] = frame[FR_INCARNATION];
        record[LP_INSTANCE] = frame[FR_INSTANCE];
        record[LP_PLAYER] = look[LS_PLAYER];
        record[LP_KIND] = look[LS_KIND];
        record[LP_AMOUNT] = look[LS_AMOUNT];
        record[LP_FIRST] = look[LS_TOP];
        record[LP_FIRST_INCARNATION] = look[LS_INCARNATION];
        record[LP_SECOND] = look[LS_SECOND_TOP];
        record[LP_SECOND_INCARNATION] = look[LS_SECOND_INCARNATION];
        record[LP_FIRST_DESTINATION] = record[LP_SECOND_DESTINATION] = -1;
        meta[PM_MODE] = PMODE_SURVEIL;
        meta[PM_ACTOR] = look[LS_PLAYER];
        meta[PM_KIND] = POLICY_LOOK_KIND;
        meta[PM_CURSOR] = 0;
        meta[PM_COUNT] = look[LS_AMOUNT];
        meta[PM_TURN] = header[H_TURN];
        meta[PM_STEP] = header[H_TURN_STEP];
        meta[PM_BOUNDARY_STEPS] = header[H_STEPS];
        ++meta[PM_REQUEST];
        ++meta[PM_DECISION_ID];
    }
    if (!policy_surveil_lease(header, objects, look, stack, record, slots)) {
        policy_fault(meta, 9002);
        return;
    }
    policy_surveil_offers(meta, record, outcomes, all_offers + game * POLICY_OFFERS * 3);
}

__device__ void policy_surveil_select(int *header, const int *objects, const int *look,
    const int *stack, const int *outcomes, int *meta, int *record, const int *handle, int *command,
    int slots) {
    if (!policy_surveil_lease(header, objects, look, stack, record, slots)) {
        policy_fault(meta, 9002);
        return;
    }
    int cursor = meta[PM_CURSOR], amount = record[LP_AMOUNT], reverse = 0;
    if (cursor < amount) {
        int destination = handle[2] == PF_GRAVE ? 1 : 0;
        if ((handle[2] != PF_GRAVE && handle[2] != PF_TOP) ||
            handle[3] != record[LP_FIRST + cursor * 2] ||
            handle[4] != record[LP_FIRST_INCARNATION + cursor * 2] ||
            !policy_surveil_completion(outcomes, record, cursor, destination)) {
            policy_fault(meta, 9002);
            return;
        }
        record[LP_FIRST_DESTINATION + cursor] = destination;
        ++meta[PM_CURSOR];
    } else {
        reverse = handle[3] == record[LP_SECOND] ? 1 : 0;
        if (handle[2] != PF_TOP || handle[3] != record[LP_FIRST + reverse * 2] ||
            handle[4] != record[LP_FIRST_INCARNATION + reverse * 2] || !outcomes[reverse * 3]) {
            policy_fault(meta, 9002);
            return;
        }
    }
    ++meta[PM_COMPONENTS];
    ++meta[PM_REQUEST];
    int mask = int(record[LP_FIRST_DESTINATION] == 1) +
               2 * int(amount == 2 && record[LP_SECOND_DESTINATION] == 1);
    if (cursor < amount && (meta[PM_CURSOR] < amount || (amount == 2 && !mask))) {
        meta[PM_OFFER_COUNT] = 0;
        meta[PM_STATUS] = 1;
        return;
    }
    int variant = mask ? mask + 1 : reverse;
    if (!outcomes[variant * 3]) {
        policy_fault(meta, 9002);
        return;
    }
    command[0] = CMD_LOOK_CHOICE;
    command[LOOK_CMD_PLAYER] = meta[PM_ACTOR];
    command[LOOK_CMD_CHOICE] = mask;
    command[LOOK_CMD_RETAINED_ORDER] = reverse;
    command[4] = 0;
    header[H_COMMAND] = 0;
    header[H_COMMAND_COUNT] = 1;
    meta[PM_KIND] = 0;
    meta[PM_STATUS] = 0;
    meta[PM_OFFER_COUNT] = 0;
    ++meta[PM_SEMANTIC_DECISIONS];
}
