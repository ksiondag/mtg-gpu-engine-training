// Responses to existing native pre-entry and legend-SBA envelopes. This layer
// borrows certified membership; ordinary rule commands own every game mutation.
__device__ bool policy_entry_legend_identity(const int *h, const int *objects, const int *stack,
    const int *options, const int *record, int slots) {
    if (h[H_MODE] != M_OBJECT_CHOICE || h[H_CHOICE_REQUEST] != record[PE_REQUEST] ||
        h[H_CHOICE_FRAME] != record[PE_FRAME] || h[H_CHOICE_PLAYER] != record[PE_PLAYER] ||
        h[H_CHOICE_KIND] != record[PE_KIND] || h[H_CHOICE_SUBJECT] != record[PE_SUBJECT] ||
        h[H_CHOICE_SUBJECT_INCARNATION] != record[PE_SUBJECT_INCARNATION] ||
        h[H_PC] != record[PE_PC] || h[H_CHOICE_FILTER] != record[PE_FILTER] ||
        h[H_CHOICE_DEFINITION] != record[PE_DEFINITION] ||
        h[H_CHOICE_ANSWER] != record[PE_ANSWER] ||
        h[H_ENTRY_ANNOUNCEMENT] != record[PE_ENTRY_ANNOUNCEMENT] ||
        h[H_LEGEND_SBA_ACTIVE] != record[PE_LEGEND_SBA_ACTIVE]) {
        return false;
    }
    int subject = record[PE_SUBJECT];
    if (subject <= 0 || subject >= slots ||
        objects[subject * OBJECT_WORDS + F_INCARNATION] != record[PE_SUBJECT_INCARNATION]) {
        return false;
    }
    // A stackless entry/SBA is real; do not fabricate a resolving frame.
    if (record[PE_FRAME]) {
        if (!h[H_STACK_COUNT]) {
            return false;
        }
        const int *frame = stack + (h[H_STACK_COUNT] - 1) * FRAME_WORDS;
        if (frame[FR_INSTANCE] != record[PE_FRAME] || frame[FR_SOURCE] != record[PE_SOURCE] ||
            frame[FR_INCARNATION] != record[PE_INCARNATION] ||
            frame[FR_CONTROLLER] != record[PE_CONTROLLER]) {
            return false;
        }
    }
    if (record[PE_KIND] == CHOICE_KIND_LEGEND_KEEP) {
        for (int slot = 0; slot < slots; ++slot) {
            int lifetime = record[PE_WORDS + slot];
            if (options[slot] != lifetime) {
                return false;
            }
            if (lifetime && (!slot || objects[slot * OBJECT_WORDS + F_ZONE] != Z_BATTLEFIELD ||
                                objects[slot * OBJECT_WORDS + F_INCARNATION] != lifetime ||
                                objects[slot * OBJECT_WORDS + F_CONTROLLER] != record[PE_PLAYER])) {
                return false;
            }
        }
    }
    return true;
}

extern "C" __global__ void policy_entry_legend_menu(const int *headers, const int *all_objects,
    const int *all_stack, const int *all_options, int *all_meta, int *all_records, int *all_offers,
    int games, int slots) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    const int *h = headers + game * HEADER_WORDS;
    int *meta = all_meta + game * PM_WORDS;
    if (h[H_COMMAND] != h[H_COMMAND_COUNT] || meta[PM_ERROR]) {
        return;
    }
    const int *objects = all_objects + (long long)game * slots * OBJECT_WORDS;
    const int *stack = all_stack + game * QUEUE * FRAME_WORDS;
    const int *options = all_options + game * slots;
    int *record = all_records + game * POLICY_RECORD_WORDS;
    if ((meta[PM_MODE] == PMODE_COLOR || meta[PM_MODE] == PMODE_LEGEND_KEEP) &&
        meta[PM_STATUS] == 1 && meta[PM_BOUNDARY_STEPS] == h[H_STEPS]) {
        if (!policy_entry_legend_identity(h, objects, stack, options, record, slots)) {
            policy_fault(meta, 9002);
        }
        return;
    }
    if (h[H_MODE] != M_OBJECT_CHOICE || (h[H_CHOICE_KIND] != CHOICE_KIND_ENTRY_COLOR &&
                                            h[H_CHOICE_KIND] != CHOICE_KIND_LEGEND_KEEP)) {
        return;
    }
    int player = h[H_CHOICE_PLAYER], subject = h[H_CHOICE_SUBJECT];
    bool legend = h[H_CHOICE_KIND] == CHOICE_KIND_LEGEND_KEEP;
    if (player < 0 || player >= PLAYER_COUNT || h[H_CHOICE_REQUEST] <= 0 || subject <= 0 ||
        subject >= slots || h[H_CHOICE_ANSWER] != -1 ||
        objects[subject * OBJECT_WORDS + F_INCARNATION] != h[H_CHOICE_SUBJECT_INCARNATION] ||
        (legend && (h[H_CHOICE_FRAME] || !h[H_LEGEND_SBA_ACTIVE]))) {
        policy_fault(meta, 9002);
        return;
    }
    const int *frame = nullptr;
    if (h[H_CHOICE_FRAME]) {
        if (!h[H_STACK_COUNT]) {
            policy_fault(meta, 9002);
            return;
        }
        frame = stack + (h[H_STACK_COUNT] - 1) * FRAME_WORDS;
        if (frame[FR_INSTANCE] != h[H_CHOICE_FRAME]) {
            policy_fault(meta, 9002);
            return;
        }
    }
    int *offers = all_offers + game * POLICY_OFFERS * 3;
    int count = 0;
    if (legend) {
        for (int slot = 0; slot < slots; ++slot) {
            record[PE_WORDS + slot] = options[slot];
            if (!options[slot]) {
                continue;
            }
            const int *object = objects + slot * OBJECT_WORDS;
            if (!slot || object[F_ZONE] != Z_BATTLEFIELD || object[F_CONTROLLER] != player ||
                object[F_INCARNATION] != options[slot]) {
                policy_fault(meta, 9002);
                return;
            }
            if (count == POLICY_OFFERS) {
                policy_fault(meta, 9008);
                return;
            }
            if (count >= POLICY_OFFERS) {
                policy_fault(meta, 9008);
                return;
            }
            offers[count * 3] = PF_SELECT;
            offers[count * 3 + 1] = slot;
            offers[count * 3 + 2] = options[slot];
            ++count;
        }
    } else {
        for (int color = 0; color < 5; ++color) {
            if (count >= POLICY_OFFERS) {
                policy_fault(meta, 9008);
                return;
            }
            offers[count * 3] = PF_COLOR;
            offers[count * 3 + 1] = subject;
            offers[count * 3 + 2] = color;
            ++count;
        }
    }
    if (!count) {
        policy_fault(meta, 9005);
        return;
    }
    record[PE_REQUEST] = h[H_CHOICE_REQUEST];
    record[PE_FRAME] = h[H_CHOICE_FRAME];
    record[PE_PLAYER] = player;
    record[PE_KIND] = h[H_CHOICE_KIND];
    record[PE_SUBJECT] = subject;
    record[PE_SUBJECT_INCARNATION] = h[H_CHOICE_SUBJECT_INCARNATION];
    record[PE_PC] = h[H_PC];
    record[PE_FILTER] = h[H_CHOICE_FILTER];
    record[PE_DEFINITION] = h[H_CHOICE_DEFINITION];
    record[PE_ANSWER] = h[H_CHOICE_ANSWER];
    record[PE_ENTRY_ANNOUNCEMENT] = h[H_ENTRY_ANNOUNCEMENT];
    record[PE_LEGEND_SBA_ACTIVE] = h[H_LEGEND_SBA_ACTIVE];
    record[PE_SOURCE] = frame ? frame[FR_SOURCE] : 0;
    record[PE_INCARNATION] = frame ? frame[FR_INCARNATION] : 0;
    record[PE_CONTROLLER] = frame ? frame[FR_CONTROLLER] : 0;
    meta[PM_MODE] = legend ? PMODE_LEGEND_KEEP : PMODE_COLOR;
    meta[PM_ACTOR] = player;
    meta[PM_KIND] = meta[PM_COUNT] = meta[PM_CURSOR] = 0;
    meta[PM_STATUS] = 1;
    meta[PM_OFFER_COUNT] = count;
    meta[PM_TURN] = h[H_TURN];
    meta[PM_STEP] = h[H_TURN_STEP];
    meta[PM_BOUNDARY_STEPS] = h[H_STEPS];
    ++meta[PM_REQUEST];
    ++meta[PM_DECISION_ID];
}

__device__ void policy_entry_legend_select(int *h, const int *objects, const int *stack,
    const int *options, int *meta, const int *record, const int *handle, int *command, int slots) {
    if (!policy_entry_legend_identity(h, objects, stack, options, record, slots)) {
        policy_fault(meta, 9002);
        return;
    }
    int source = handle[3], operand = handle[4];
    bool legend = record[PE_KIND] == CHOICE_KIND_LEGEND_KEEP;
    bool valid = legend ? handle[2] == PF_SELECT && source > 0 && source < slots &&
                              options[source] > 0 && operand == options[source]
                        : handle[2] == PF_COLOR && source == record[PE_SUBJECT] && operand >= 0 &&
                              operand < 5;
    if (!valid) {
        policy_fault(meta, 9002);
        return;
    }
    for (int word = 0; word < COMMAND_WORDS; ++word) {
        command[word] = 0;
    }
    if (legend) {
        command[0] = CMD_CHOOSE_OBJECT;
        command[OBJECT_CHOICE_CMD_SLOT] = source;
        command[OBJECT_CHOICE_CMD_INCARNATION] = operand;
        command[OBJECT_CHOICE_CMD_PLAYER] = record[PE_PLAYER];
        command[OBJECT_CHOICE_CMD_REQUEST] = record[PE_REQUEST];
    } else {
        command[0] = CMD_CHOOSE_RESOLUTION;
        command[RESOLUTION_CHOICE_CMD_VALUE] = operand;
        command[RESOLUTION_CHOICE_CMD_PLAYER] = record[PE_PLAYER];
        command[RESOLUTION_CHOICE_CMD_REQUEST] = record[PE_REQUEST];
    }
    h[H_COMMAND] = 0;
    h[H_COMMAND_COUNT] = 1;
    meta[PM_STATUS] = 0;
    meta[PM_OFFER_COUNT] = 0;
    ++meta[PM_REQUEST];
    ++meta[PM_SEMANTIC_DECISIONS];
    ++meta[PM_COMPONENTS];
}
