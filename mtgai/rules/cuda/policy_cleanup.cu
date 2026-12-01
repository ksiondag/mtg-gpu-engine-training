// Stage a complete CR514.1 discard set; the maintained rules service commits it.
__device__ void policy_cleanup_menu(const int *header, const int *objects, const int *members,
    int *meta, const int *records, int *offers, int slots) {
    int required = members[0], cursor = meta[PM_CURSOR];
    if (required <= 0 || required >= POLICY_PHYSICAL_SLOTS || cursor < 0 || cursor >= required ||
        (meta[PM_COUNT] >= 0 && meta[PM_COUNT] != required)) {
        policy_fault(meta, 9004);
        return;
    }
    meta[PM_COUNT] = required;
    int count = 0;
    for (int slot = 1; slot < slots; ++slot) {
        if (!members[slot]) {
            continue;
        }
        bool selected = false;
        for (int index = 0; index < cursor; ++index) {
            const int *record = records + index * 4;
            if (record[0] <= 0 || record[0] >= slots || !members[record[0]] ||
                objects[record[0] * OBJECT_WORDS + F_INCARNATION] != record[1]) {
                policy_fault(meta, 9002);
                return;
            }
            selected |= record[0] == slot;
        }
        if (!selected) {
            if (count >= POLICY_OFFERS) {
                policy_fault(meta, 9008);
                return;
            }
            offers[count * 3] = PF_DISCARD;
            offers[count * 3 + 1] = slot;
            offers[count * 3 + 2] = objects[slot * OBJECT_WORDS + F_INCARNATION];
            ++count;
        }
    }
    meta[PM_OFFER_COUNT] = count;
    if (count < required - cursor) {
        policy_fault(meta, 9004);
    }
}

extern "C" __global__ void policy_cleanup_prepare(const int *all_headers, const int *all_objects,
    const int *all_members, int *all_meta, const int *all_records, int *all_offers, int games,
    int slots) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    const int *header = all_headers + game * HEADER_WORDS;
    int *meta = all_meta + game * PM_WORDS;
    if (header[H_MODE] != M_TURN_ACTION || header[H_TURN_STEP] != STEP_CLEANUP ||
        header[H_COMMAND] != header[H_COMMAND_COUNT] || meta[PM_ERROR] ||
        meta[PM_MODE] != PMODE_DISCARD || meta[PM_STATUS] != 1) {
        return;
    }
    policy_cleanup_menu(header, all_objects + (long long)game * slots * OBJECT_WORDS,
        all_members + game * slots, meta, all_records + game * POLICY_RECORD_WORDS,
        all_offers + game * POLICY_OFFERS * 3, slots);
}

__device__ void policy_cleanup_select(int *header, const int *objects, int *meta, int *records,
    int *selections, int selection_capacity, int *command, const int *handle, int slots) {
    int cursor = meta[PM_CURSOR], count = meta[PM_COUNT], slot = handle[3];
    if (handle[2] != PF_DISCARD || slot <= 0 || slot >= slots || cursor < 0 || count <= cursor ||
        count > selection_capacity || count >= POLICY_PHYSICAL_SLOTS ||
        objects[slot * OBJECT_WORDS + F_ZONE] != Z_HAND ||
        objects[slot * OBJECT_WORDS + F_OWNER] != meta[PM_ACTOR] ||
        objects[slot * OBJECT_WORDS + F_INCARNATION] != handle[4]) {
        policy_fault(meta, 9002);
        return;
    }
    for (int index = 0; index < cursor; ++index) {
        if (records[index * 4] == slot) {
            policy_fault(meta, 9001);
            return;
        }
    }
    records[cursor * 4] = slot;
    records[cursor * 4 + 1] = handle[4];
    records[cursor * 4 + 2] = records[cursor * 4 + 3] = 0;
    ++meta[PM_CURSOR];
    ++meta[PM_COMPONENTS];
    ++meta[PM_REQUEST];
    meta[PM_STATUS] = 0;
    meta[PM_OFFER_COUNT] = 0;
    if (meta[PM_CURSOR] != count) {
        // No world change, command or chance work until the whole set is ready.
        meta[PM_STATUS] = 1;
        return;
    }
    for (int index = 0; index < count; ++index) {
        selections[index * SELECTION_WORDS + SEL_SLOT] = records[index * 4];
        selections[index * SELECTION_WORDS + SEL_INCARNATION] = records[index * 4 + 1];
    }
    command[0] = CMD_DISCARD_TO_LIMIT;
    command[1] = 0;
    command[2] = count;
    command[3] = meta[PM_ACTOR];
    command[4] = 0;
    header[H_COMMAND] = 0;
    header[H_COMMAND_COUNT] = 1;
    ++meta[PM_SEMANTIC_DECISIONS];
}
