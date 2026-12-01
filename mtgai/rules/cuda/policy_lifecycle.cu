// Byte-copy contracts keep lifecycle independent of native gameplay layout.
// Per-episode input journal: operation, operand, five observed handle words,
// and the native chance stream after the operation. Not policy observations.
extern "C" __global__ void lifecycle_journal(long long *records, int *counts, const bool *mask,
    int operation, const long long *selected, const int *handles, const int *headers,
    int header_words, int rng_field, int budget, int capacity, int games) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games || !mask[game]) {
        return;
    }
    int index = counts[game]++;
    if (index >= capacity) {
        return; // The caller preflights capacity before applying an operation.
    }
    long long *row = records + ((long long)game * capacity + index) * 8;
    row[0] = operation;
    row[1] = operation == 1 ? selected[game] : budget;
    for (int word = 0; word < 5; ++word) {
        row[2 + word] = operation == 1 && selected[game] >= 0 && selected[game] < 256
                            ? handles[((long long)game * 256 + selected[game]) * 5 + word]
                            : 0;
    }
    row[7] = headers[game * header_words + rng_field];
}

__device__ void lifecycle_copy(unsigned char *to, const unsigned char *from, long long bytes) {
    for (long long word = threadIdx.x; word < bytes / 4; word += blockDim.x) {
        ((unsigned int *)to)[word] = ((const unsigned int *)from)[word];
    }
    for (long long byte = bytes / 4 * 4 + threadIdx.x; byte < bytes; byte += blockDim.x) {
        to[byte] = from[byte];
    }
}

// Public seed IDs retain the current uint32 RNG. See chance_seeds.py.
__device__ unsigned int lifecycle_native_seed(long long seed) {
    if (seed <= 0xffffffffLL) {
        return (unsigned int)seed;
    }
    unsigned long long word = (unsigned long long)seed + 0x9e3779b97f4a7c15ULL;
    word = (word ^ (word >> 30)) * 0xbf58476d1ce4e5b9ULL;
    word = (word ^ (word >> 27)) * 0x94d049bb133111ebULL;
    word ^= word >> 31;
    return (unsigned int)(word ^ (word >> 32));
}

extern "C" __global__ void lifecycle_reset(const long long *copies, int fields,
    const long long *zeroes, int zero_fields, const long long *indices, int bank_size,
    const long long *seeds, long long *native_seeds, const int *old_requests,
    const long long *episodes, const bool *mask, int *faults, int games) {
    int game = blockIdx.x;
    if (game >= games || !mask[game]) {
        return;
    }
    long long selected = indices[game];
    bool valid = selected >= 0 && selected < bank_size && seeds[game] >= 0 &&
                 old_requests[game] != 2147483647 && episodes[game] != 0x7fffffffffffffffLL;
    if (!valid) {
        if (threadIdx.x == 0) {
            faults[game] = 9011;
        }
        return;
    }
    if (threadIdx.x == 0) {
        native_seeds[game] = lifecycle_native_seed(seeds[game]);
    }
    for (int field = 0; field < fields; ++field) {
        const long long *row = copies + field * 3;
        lifecycle_copy((unsigned char *)row[0] + game * row[2],
            (const unsigned char *)row[1] + selected * row[2], row[2]);
    }
    for (int field = 0; field < zero_fields; ++field) {
        const long long *row = zeroes + field * 2;
        unsigned char *to = (unsigned char *)row[0] + game * row[1];
        for (long long word = threadIdx.x; word < row[1] / 4; word += blockDim.x) {
            ((unsigned int *)to)[word] = 0;
        }
    }
}

extern "C" __global__ void lifecycle_epoch(int *meta, int words, int request_field,
    const int *old_requests, long long *episodes, bool *enabled, int *faults, const bool *mask,
    int games) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games || !mask[game] || faults[game]) {
        return;
    }
    if (old_requests[game] == 2147483647 || episodes[game] == 0x7fffffffffffffffLL) {
        faults[game] = 9011;
        enabled[game] = false;
        return;
    }
    meta[game * words + request_field] = old_requests[game] + 1;
    ++episodes[game];
    enabled[game] = true;
}

// Initial-only composition from a linear individual bank, never K-by-K matchups.
// Count words are main, physical, subscriptions, canonical prefix, pool known.
extern "C" __global__ void lifecycle_individual_reset(const long long *copies, int fields,
    const long long *zeroes, int zero_fields, const long long *object_fields,
    int object_field_count, int *headers, int *subscriptions, const int *bank_subscriptions,
    const int *counts, int bank_size, int object_stride, int subscription_stride,
    const long long *indices, const long long *seeds, long long *native_seeds,
    const int *old_requests, const long long *episodes, const bool *mask, int *faults, int games,
    int slots, int header_words, int subscription_count_field, int outside_format_field,
    int outside_complete_field, int subscription_capacity, int subscription_words, int source_field,
    int controller_field, int object_owner_field, int object_controller_field,
    int known_outside_format) {
    int game = blockIdx.x;
    if (game >= games || !mask[game]) {
        return;
    }
    long long selected[2] = {indices[game * 2], indices[game * 2 + 1]};
    bool valid = selected[0] >= 0 && selected[0] < bank_size && selected[1] >= 0 &&
                 selected[1] < bank_size && seeds[game] >= 0 && old_requests[game] != 2147483647 &&
                 episodes[game] != 0x7fffffffffffffffLL;
    int main[2] = {0, 0}, physical[2] = {0, 0}, bound[2] = {0, 0}, prefix[2] = {0, 0};
    int known = 0;
    if (valid) {
        for (int player = 0; player < 2; ++player) {
            const int *row = counts + selected[player] * 5;
            main[player] = row[0];
            physical[player] = row[1];
            bound[player] = row[2];
            prefix[player] = row[3];
            valid &= main[player] >= 40 && main[player] <= 64 && physical[player] >= main[player] &&
                     physical[player] <= object_stride && prefix[player] >= 0 &&
                     prefix[player] <= bound[player] && bound[player] <= subscription_stride &&
                     row[4] >= 0 && row[4] <= 1;
            known |= row[4] << player;
        }
        valid &=
            physical[0] + physical[1] + 1 <= slots && bound[0] + bound[1] <= subscription_capacity;
    }
    if (!valid) {
        if (threadIdx.x == 0) {
            faults[game] = 9011;
        }
        return;
    }
    for (int field = 0; field < fields; ++field) {
        const long long *row = copies + field * 3;
        lifecycle_copy(
            (unsigned char *)row[0] + game * row[2], (const unsigned char *)row[1], row[2]);
    }
    for (int field = 0; field < zero_fields; ++field) {
        const long long *row = zeroes + field * 2;
        unsigned char *to = (unsigned char *)row[0] + game * row[1];
        for (long long word = threadIdx.x; word < row[1] / 4; word += blockDim.x) {
            ((unsigned int *)to)[word] = 0;
        }
    }
    __syncthreads();
    for (int player = 0; player < 2; ++player) {
        int main_base = 1 + (player ? main[0] : 0);
        int pool_base = 1 + main[0] + main[1] + (player ? physical[0] - main[0] : 0);
        for (int field = 0; field < object_field_count; ++field) {
            const long long *packet = object_fields + field * 3;
            int words = packet[2];
            int *to = (int *)packet[0] + (long long)game * slots * words;
            const int *from = (const int *)packet[1] + selected[player] * object_stride * words;
            for (int item = threadIdx.x; item < physical[player] * words; item += blockDim.x) {
                int object = item / words, word = item % words;
                int target =
                    object < main[player] ? main_base + object : pool_base + object - main[player];
                int value = from[item];
                if (field == 0 && (word == object_owner_field || word == object_controller_field)) {
                    value = player;
                }
                to[target * words + word] = value;
            }
        }
        const int *from =
            bank_subscriptions + selected[player] * subscription_stride * subscription_words;
        int *to = subscriptions + (long long)game * subscription_capacity * subscription_words;
        for (int item = threadIdx.x; item < bound[player] * subscription_words;
            item += blockDim.x) {
            int row = item / subscription_words, word = item % subscription_words;
            int target = row < prefix[player]
                             ? (player ? prefix[0] : 0) + row
                             : prefix[0] + prefix[1] + (player ? bound[0] - prefix[0] : 0) + row -
                                   prefix[player];
            int value = from[item];
            if (word == source_field) {
                value += player ? main[0] : 0;
            } else if (word == controller_field) {
                value = player;
            }
            to[target * subscription_words + word] = value;
        }
    }
    if (threadIdx.x == 0) {
        int *header = headers + game * header_words;
        header[subscription_count_field] = bound[0] + bound[1];
        header[outside_format_field] = known ? known_outside_format : 0;
        header[outside_complete_field] = known;
        native_seeds[game] = lifecycle_native_seed(seeds[game]);
    }
}

// Preflight capacity/ready rows before leasing or copying any record.
extern "C" __global__ void lifecycle_capture(const bool *mask, const long long *status,
    bool *leased, long long *ids, long long *next_id, long long *slots, long long *result,
    int *errors, int games, int capacity) {
    int need = 0, free = 0;
    bool valid = true;
    for (int game = 0; game < games; ++game) {
        slots[game] = result[game] = -1;
        errors[game] = 0;
        need += mask[game];
        valid &= !mask[game] || status[game] == 1;
    }
    for (int slot = 0; slot < capacity; ++slot) {
        free += !leased[slot];
    }
    valid &= free >= need && next_id[0] > 0 && next_id[0] <= 0x7fffffffffffffffLL - need;
    if (!valid) {
        for (int game = 0; game < games; ++game) {
            errors[game] = mask[game] ? 1012 : 0;
        }
        return;
    }
    int cursor = 0;
    for (int game = 0; game < games; ++game) {
        if (!mask[game]) {
            continue;
        }
        while (leased[cursor]) {
            ++cursor;
        }
        slots[game] = cursor;
        ids[cursor] = result[game] = next_id[0]++;
        leased[cursor++] = true;
    }
}

extern "C" __global__ void lifecycle_capture_copy(
    const long long *copies, int fields, const long long *slots, int games) {
    int game = blockIdx.x / fields, field = blockIdx.x % fields;
    if (game >= games || slots[game] < 0) {
        return;
    }
    const long long *row = copies + field * 3;
    lifecycle_copy((unsigned char *)row[1] + slots[game] * row[2],
        (const unsigned char *)row[0] + game * row[2], row[2]);
}

// One independently owned output arena per query; later queries cannot alias it.
extern "C" __global__ void lifecycle_query(const long long *fields, int count,
    const long long *slots, const bool *valid, const bool *mask, unsigned char *arena,
    int queries) {
    int query = blockIdx.x / count, field = blockIdx.x % count;
    if (query >= queries) {
        return;
    }
    const long long *entry = fields + field * 4;
    unsigned char *to = arena + entry[2] * queries + entry[1] * query;
    int kind = entry[3];
    if (kind >= 4) {
        if (threadIdx.x == 0) {
            if (kind == 4) {
                *(bool *)to = valid[query];
            } else {
                *(long long *)to = mask[query] && !valid[query] ? 1012 : 0;
            }
        }
    } else if (valid[query]) {
        lifecycle_copy(to, (const unsigned char *)entry[0] + slots[query] * entry[1], entry[1]);
    } else {
        for (long long word = threadIdx.x; word < entry[1] / 4; word += blockDim.x) {
            ((unsigned int *)to)[word] = 0;
        }
        for (long long byte = entry[1] / 4 * 4 + threadIdx.x; byte < entry[1]; byte += blockDim.x) {
            to[byte] = 0;
        }
        __syncthreads();
        if (threadIdx.x == 0) {
            if (kind == 1) {
                *(long long *)to = mask[query] ? 3 : 0;
            } else if (kind == 2) {
                *(long long *)to = mask[query] ? 1012 : 0;
            } else if (kind == 3) {
                *(long long *)to = -1;
            }
        }
    }
}
