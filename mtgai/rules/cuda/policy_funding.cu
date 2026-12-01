// Rule-neutral capacitated matching over native-validated one-unit supplies.
// This selects an existence witness, never a policy's actual payment choice.
__device__ int policy_invoice_masks(const int *invoice, int *masks) {
    long long total = invoice[0] + (long long)invoice[8];
    if (invoice[0] < 0 || invoice[8] < 0 || (invoice[7] & ~63) || (invoice[8] && !invoice[7])) {
        return -1;
    }
    for (int color = 0; color < MANA_TYPE_COUNT; ++color) {
        if (invoice[1 + color] < 0) {
            return -1;
        }
        total += invoice[1 + color];
    }
    if (total > POLICY_COST_UNITS) {
        return -1;
    }
    int count = 0;
    for (int n = 0; n < invoice[0]; ++n) {
        masks[count++] = 63;
    }
    for (int color = 0; color < MANA_TYPE_COUNT; ++color) {
        for (int n = 0; n < invoice[1 + color]; ++n) {
            masks[count++] = 1 << color;
        }
    }
    for (int n = 0; n < invoice[8]; ++n) {
        masks[count++] = invoice[7];
    }
    return count;
}

__device__ bool policy_unrestricted_pool(
    const int *mana, const int *lots, int actor, const int *spent, int *pool) {
    for (int color = 0; color < MANA_TYPE_COUNT; ++color) {
        pool[color] = mana[actor * MANA_TYPE_COUNT + color] - (spent ? spent[color] : 0);
    }
    for (int row = 0; row < RESTRICTED_MANA_LOTS; ++row) {
        const int *lot = lots + row * RESTRICTED_LOT_WORDS;
        if (lot[RML_AMOUNT] && lot[RML_PLAYER] == actor) {
            pool[lot[RML_COLOR]] -= lot[RML_AMOUNT];
        }
    }
    for (int color = 0; color < MANA_TYPE_COUNT; ++color) {
        if (pool[color] < 0) {
            return false;
        }
    }
    return true;
}

__device__ bool policy_fund(const int *masks, int count, unsigned paid, const int *sources,
    int slots, const int *pool, int excluded, int *assignment, int unavailable) {
    for (int unit = 0; unit < count; ++unit) {
        assignment[unit] = -1;
    }
    for (int unit = 0; unit < count; ++unit) {
        if (paid & (1u << unit)) {
            continue;
        }
        int parent[POLICY_COST_UNITS], queue[POLICY_COST_UNITS];
        bool seen[POLICY_PHYSICAL_SLOTS + MANA_TYPE_COUNT] = {false};
        for (int n = 0; n < count; ++n) {
            parent[n] = -2;
        }
        int head = 0, tail = 1, found = -1, endpoint = -1;
        queue[0] = unit;
        parent[unit] = -1;
        while (head < tail && found < 0) {
            int need = queue[head++];
            for (int supply = 1; supply < slots + MANA_TYPE_COUNT; ++supply) {
                if (supply == excluded || supply == unavailable || seen[supply]) {
                    continue;
                }
                int colors = supply < slots ? sources[supply] : 1 << (supply - slots);
                int capacity = supply < slots ? int(colors != 0) : pool[supply - slots];
                if (!capacity || !(colors & masks[need])) {
                    continue;
                }
                seen[supply] = true;
                int used = 0;
                for (int old = 0; old < unit; ++old) {
                    used += assignment[old] == supply;
                }
                if (used < capacity) {
                    found = need;
                    endpoint = supply;
                    break;
                }
                for (int old = 0; old < unit; ++old) {
                    if (assignment[old] == supply && parent[old] == -2) {
                        parent[old] = need;
                        queue[tail++] = old;
                    }
                }
            }
        }
        if (found < 0) {
            return false;
        }
        while (found >= 0) {
            int previous = assignment[found];
            assignment[found] = endpoint;
            endpoint = previous;
            found = parent[found];
        }
    }
    return true;
}
