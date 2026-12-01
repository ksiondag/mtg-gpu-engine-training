// Conditional declaration construction. These are policy factors, never UI edits.
// Simultaneous menace deficits require distinct unused blockers. This is graph
// matching over the rule service's eligibility edges, not another MTG evaluator.
__device__ bool policy_completion(const int *meta, const int *records, const int *objects,
    const int *stats, const signed char *edges, int slots, int chosen) {
    if (meta[PM_KIND] != 2) {
        return true;
    }
    int blocked[POLICY_PHYSICAL_SLOTS] = {0}, match[POLICY_PHYSICAL_SLOTS],
        parent[POLICY_PHYSICAL_SLOTS], queue[POLICY_PHYSICAL_SLOTS];
    int n = meta[PM_COUNT], cursor = meta[PM_CURSOR];
    for (int index = 0; index < n; ++index) {
        match[index] = -1;
        int destination = index == cursor ? chosen : records[index * 4 + 2];
        if (index <= cursor && destination > 0) {
            ++blocked[destination];
        }
    }
    for (int target = 1; target < slots; ++target) {
        if (blocked[target] != 1 || !(stats[target * STAT_WORDS + STAT_KEYWORDS] & KW_MENACE)) {
            continue;
        }
        for (int slot = 0; slot < slots; ++slot) {
            parent[slot] = -1;
        }
        int head = 0, tail = 1;
        queue[0] = target;
        parent[target] = target;
        bool found = false;
        while (head < tail && !found) {
            int need = queue[head++];
            for (int index = cursor + 1; index < n; ++index) {
                int source = records[index * 4];
                if (edges[source * slots + need] != 1) {
                    continue;
                }
                int previous = match[index];
                if (previous < 0) {
                    match[index] = need;
                    while (need != target) {
                        int earlier = parent[need];
                        for (int other = cursor + 1; other < n; ++other) {
                            if (other != index && match[other] == need) {
                                match[other] = earlier;
                                index = other;
                                break;
                            }
                        }
                        need = earlier;
                    }
                    found = true;
                    break;
                }
                if (parent[previous] < 0) {
                    parent[previous] = need;
                    queue[tail++] = previous;
                }
            }
        }
        if (!found) {
            return false;
        }
    }
    return true;
}

extern "C" __global__ void policy_combat_menu(const int *all_objects, const int *all_stats,
    const int *all_members, const signed char *all_edges, const int *all_indices, int *all_meta,
    int *all_records, int *all_offers, int games, int slots) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    int *meta = all_meta + game * PM_WORDS;
    if (meta[PM_KIND] < 1 || meta[PM_KIND] > 2 || meta[PM_ERROR] || meta[PM_STATUS] != 1) {
        return;
    }
    const int *objects = all_objects + (long long)game * slots * OBJECT_WORDS;
    const int *stats = all_stats + (long long)game * slots * STAT_WORDS;
    const int *members = all_members + game * slots;
    const signed char *edges = all_edges + (long long)game * slots * slots;
    const int *indices = all_indices + game * POLICY_PHYSICAL_SLOTS;
    int *records = all_records + game * POLICY_RECORD_WORDS;
    int *offers = all_offers + game * 256 * 3;
    if (meta[PM_COUNT] < 0) {
        int count = 0;
        for (int source = 1; source < slots; ++source) {
            if (members[source] < 0) {
                policy_fault(meta, 9004);
                return;
            }
            if (!members[source]) {
                continue;
            }
            int at = count;
            while (at && indices[source] < indices[records[(at - 1) * 4]]) {
                for (int key = 0; key < 4; ++key) {
                    records[at * 4 + key] = records[(at - 1) * 4 + key];
                }
                --at;
            }
            records[at * 4] = source;
            records[at * 4 + 1] = objects[source * OBJECT_WORDS + F_INCARNATION];
            records[at * 4 + 2] = -2;
            records[at * 4 + 3] = 0;
            ++count;
        }
        if (count > DECLARATIONS) {
            policy_fault(meta, 9008);
            return;
        }
        meta[PM_COUNT] = count;
    }
    int cursor = meta[PM_CURSOR], count = meta[PM_COUNT];
    for (int index = 0; index < count; ++index) {
        const int *record = records + index * 4;
        if (objects[record[0] * OBJECT_WORDS + F_INCARNATION] != record[1] ||
            members[record[0]] != 1) {
            policy_fault(meta, 9002);
            return;
        }
    }
    if (cursor == count) {
        offers[0] = PF_COMMIT;
        offers[1] = offers[2] = 0;
        meta[PM_OFFER_COUNT] = 1;
        return;
    }
    int source = records[cursor * 4], used = 0;
    for (int target = -1; target < slots; ++target) {
        if (target >= 0 && edges[source * slots + target] < 0) {
            policy_fault(meta, 9004);
            return;
        }
        if (target >= 0 && edges[source * slots + target] != 1) {
            continue;
        }
        if (!policy_completion(meta, records, objects, stats, edges, slots, target)) {
            continue;
        }
        if (used >= POLICY_OFFERS) {
            policy_fault(meta, 9008);
            return;
        }
        offers[used * 3] = target < 0 ? PF_SKIP : PF_ASSIGN;
        offers[used * 3 + 1] = source;
        offers[used * 3 + 2] = target < 0 ? 0 : target;
        ++used;
    }
    meta[PM_OFFER_COUNT] = used;
    if (!used) {
        policy_fault(meta, 9005);
    }
}

__device__ void policy_combat_select(int *header, const int *objects, int *meta, int *records,
    int *declarations, int *command, const int *handle, int slots) {
    int cursor = meta[PM_CURSOR], count = meta[PM_COUNT], family = handle[2];
    if (family == PF_SKIP || family == PF_ASSIGN) {
        int *record = records + cursor * 4;
        if (cursor >= count || record[0] != handle[3] ||
            objects[record[0] * OBJECT_WORDS + F_INCARNATION] != record[1]) {
            policy_fault(meta, 9002);
            return;
        }
        record[2] = family == PF_SKIP ? -1 : handle[4];
        record[3] = record[2] > 0 ? objects[record[2] * OBJECT_WORDS + F_INCARNATION] : 0;
        ++meta[PM_CURSOR];
        ++meta[PM_COMPONENTS];
        ++meta[PM_REQUEST];
        meta[PM_STATUS] = 0;
        return;
    }
    if (family != 202 || cursor != count) {
        policy_fault(meta, 9001);
        return;
    }
    int used = 0;
    for (int item = 0; item < count; ++item) {
        const int *record = records + item * 4;
        if (record[2] < 0) {
            continue;
        }
        int *row = declarations + used++ * DECLARATION_WORDS;
        row[0] = record[0];
        row[1] = record[1];
        if (meta[PM_KIND] == 1) {
            row[2] = record[2] ? DEFENDER_PLANESWALKER : DEFENDER_PLAYER;
            row[3] = record[2] ? record[2] : 1 - meta[PM_ACTOR];
            row[4] = record[3];
        } else {
            row[2] = record[2];
            row[3] = record[3];
            row[4] = 0;
        }
    }
    command[0] = meta[PM_KIND] == 1 ? CMD_DECLARE_ATTACKERS : CMD_DECLARE_BLOCKERS;
    command[1] = 0;
    command[2] = used;
    command[3] = meta[PM_ACTOR];
    command[4] = 0;
    header[H_COMMAND] = 0;
    header[H_COMMAND_COUNT] = 1;
    ++meta[PM_COMPONENTS];
    ++meta[PM_SEMANTIC_DECISIONS];
    ++meta[PM_REQUEST];
    meta[PM_KIND] = 0;
    meta[PM_STATUS] = 0;
    meta[PM_OFFER_COUNT] = 0;
}
