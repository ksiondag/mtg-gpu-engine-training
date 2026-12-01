__device__ bool policy_damage_live(const int *objects, int slot, int incarnation, int slots) {
    return slot > 0 && slot < slots && incarnation > 0 &&
           objects[slot * OBJECT_WORDS + F_ZONE] == Z_BATTLEFIELD &&
           objects[slot * OBJECT_WORDS + F_INCARNATION] == incarnation;
}

// Model mode 56 / family 8; one atomic constructor spans simultaneous sources.
extern "C" __global__ void policy_damage_menu(const int *all_headers,
    const PolicyDamageInfo *all_info, const bool *all_legal, int *all_meta, int *all_records,
    int *all_offers, int games) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    const int *header = all_headers + game * HEADER_WORDS;
    int *meta = all_meta + game * PM_WORDS;
    if (header[H_MODE] != M_DAMAGE_ASSIGNMENT || header[H_COMMAND] != header[H_COMMAND_COUNT] ||
        meta[PM_ERROR]) {
        return;
    }
    const PolicyDamageInfo &info = all_info[game];
    if (info.error == DP_QUERY_PENDING) {
        if (meta[PM_KIND] != POLICY_DAMAGE_KIND) {
            ++meta[PM_DECISION_ID];
            ++meta[PM_REQUEST];
        }
        meta[PM_KIND] = POLICY_DAMAGE_KIND;
        meta[PM_MODE] = PMODE_DAMAGE;
        meta[PM_ACTOR] = header[H_ACTIVE];
        meta[PM_STATUS] = 0;
        meta[PM_OFFER_COUNT] = 0;
        meta[PM_TURN] = header[H_TURN];
        meta[PM_STEP] = header[H_TURN_STEP];
        meta[PM_BOUNDARY_STEPS] = header[H_STEPS];
        meta[PM_CURSOR] = all_records[game * POLICY_RECORD_WORDS + DP_CURSOR];
        meta[PM_COUNT] = all_records[game * POLICY_RECORD_WORDS + DP_COUNT];
        return;
    }
    if (info.error) {
        policy_fault(meta, info.error == -1 ? 9014 : info.error == -2 ? 9002 : 9004);
        return;
    }
    int *record = all_records + game * POLICY_RECORD_WORDS;
    bool prefix = record[DP_COUNT] != 2 || meta[PM_KIND] == POLICY_DAMAGE_KIND;
    if (!prefix && meta[PM_MODE] == PMODE_DAMAGE && meta[PM_STATUS] == 1 &&
        meta[PM_BOUNDARY_STEPS] == header[H_STEPS]) {
        return;
    }
    int *offers = all_offers + game * POLICY_OFFERS * 3;
    int count = 0;
    for (int amount = 0; amount <= info.total; ++amount) {
        if (all_legal[game * 256 + amount]) {
            offers[count * 3] = PF_DAMAGE;
            offers[count * 3 + 1] = info.first;
            offers[count * 3 + 2] = amount;
            ++count;
        }
    }
    if (!count) {
        policy_fault(meta, 9005);
        return;
    }
    meta[PM_MODE] = PMODE_DAMAGE;
    meta[PM_ACTOR] = header[H_ACTIVE];
    meta[PM_STATUS] = 1;
    meta[PM_OFFER_COUNT] = count;
    meta[PM_TURN] = header[H_TURN];
    meta[PM_STEP] = header[H_TURN_STEP];
    meta[PM_BOUNDARY_STEPS] = header[H_STEPS];
    if (prefix) {
        if (meta[PM_KIND] != POLICY_DAMAGE_KIND) {
            ++meta[PM_DECISION_ID];
            ++meta[PM_REQUEST];
        }
        meta[PM_KIND] = POLICY_DAMAGE_KIND;
        meta[PM_CURSOR] = record[DP_CURSOR];
        meta[PM_COUNT] = record[DP_COUNT];
    } else {
        ++meta[PM_REQUEST];
        ++meta[PM_DECISION_ID];
    }
}

__device__ void policy_damage_select(int *header, const int *objects, int *meta,
    const PolicyDamageInfo &info, const bool *legal, const int *events, int *record,
    int *declarations, int *command, const int *handle, int slots) {
    int amount = handle[4];
    if (!policy_damage_lease(header, objects, events, record, slots) ||
        record[DP_CURSOR] != (meta[PM_KIND] == POLICY_DAMAGE_KIND ? meta[PM_CURSOR] : 0) ||
        handle[2] != PF_DAMAGE || handle[3] != info.first || amount < 0 || amount > info.total ||
        amount >= 256 || !legal[amount] || header[H_DAMAGE_REQUEST_ID] != info.request ||
        !policy_damage_live(objects, info.source, info.incarnation, slots) ||
        (info.first > 0 &&
            !policy_damage_live(objects, info.first, info.first_incarnation, slots)) ||
        (info.second > 0 &&
            !policy_damage_live(objects, info.second, info.second_incarnation, slots))) {
        policy_fault(meta, 9002);
        return;
    }
    int cursor = record[DP_CURSOR], count = record[DP_COUNT];
    record[DP_AMOUNT_0 + cursor] = amount;
    record[DP_RESERVED] += amount;
    ++record[DP_CURSOR];
    record[DP_SEARCH_STATUS] = DP_SEARCH_EMPTY;
    ++meta[PM_COMPONENTS];
    ++meta[PM_REQUEST];
    // Commit automatically only when every remaining source has one edge left.
    // Each forced suffix amount consumes its own source total, not a global sum.
    bool forced = true;
    for (int index = cursor + 1; index < count; ++index) {
        const int *event = events + record[DP_PACKET_0 + index] * EVENT_WORDS;
        for (int later = index + 1; later < count; ++later) {
            const int *other = events + record[DP_PACKET_0 + later] * EVENT_WORDS;
            forced &= event[E_SUBJECT] != other[E_SUBJECT];
        }
    }
    if (!forced) {
        meta[PM_CURSOR] = record[DP_CURSOR];
        meta[PM_OFFER_COUNT] = 0;
        return;
    }
    for (int index = cursor + 1; index < count; ++index) {
        const int *event = events + record[DP_PACKET_0 + index] * EVENT_WORDS;
        // The query decoded and verified this exact leased event before offering
        // the component. Encoded totals use wide arithmetic at INT_MIN too.
        int total = event[E_AMOUNT] == -1 ? -1 : int(-(long long)event[E_AMOUNT] - 1);
        if (total < 0) {
            // Legacy -1 requests require current power; defer to the next query
            // instead of guessing a source's total from another source's info.
            meta[PM_CURSOR] = record[DP_CURSOR];
            meta[PM_OFFER_COUNT] = 0;
            return;
        }
        for (int previous = 0; previous <= cursor; ++previous) {
            const int *earlier = events + record[DP_PACKET_0 + previous] * EVENT_WORDS;
            if (earlier[E_SUBJECT] == event[E_SUBJECT]) {
                total -= record[DP_AMOUNT_0 + previous];
            }
        }
        record[DP_AMOUNT_0 + index] = total;
    }
    for (int index = 0; index < count; ++index) {
        const int *event = events + record[DP_PACKET_0 + index] * EVENT_WORDS;
        int *row = declarations + index * DECLARATION_WORDS;
        row[DA_SOURCE] = event[E_SUBJECT];
        row[DA_INCARNATION] = event[E_INCARNATION];
        row[DA_RECIPIENT] = event[E_RECIPIENT] ? event[E_RECIPIENT] : -event[E_PLAYER] - 1;
        row[DA_RECIPIENT_INCARNATION] = event[E_RECIPIENT_INCARNATION];
        row[DA_AMOUNT] = record[DP_AMOUNT_0 + index];
    }
    command[0] = CMD_ASSIGN_DAMAGE;
    command[1] = 0;
    command[2] = count;
    command[3] = meta[PM_ACTOR];
    command[4] = info.request;
    header[H_COMMAND] = 0;
    header[H_COMMAND_COUNT] = 1;
    meta[PM_KIND] = 0;
    meta[PM_STATUS] = 0;
    meta[PM_OFFER_COUNT] = 0;
    ++meta[PM_SEMANTIC_DECISIONS];
}
