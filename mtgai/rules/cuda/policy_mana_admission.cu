// One cheap per-game scan schedules only complete native-admitted proposals.
extern "C" __global__ void policy_mana_compatibility_demand(const int *proposals, const int *native,
    const int *contexts, const int *summaries, int *demands, int games, int count, int capacity) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    prepare_funding_demand(proposals + (long long)game * count * ANNOUNCEMENT_WORDS,
        native + game * count * 3, contexts + game * count * 3, summaries + game * 3, count,
        capacity, demands + game * (count + PMFD_FIRST));
}

// Device-only scheduling and retention of complete native-funded proposals.
extern "C" __global__ void policy_mana_cost_routes(const int *proposals, const int *players,
    int *selected, int *selected_players, int *requested, int games, int count, int tile,
    int offset) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    requested[game] = 0;
    for (int item = 0; item < tile; ++item) {
        int row = game * count + (offset + item < count ? offset + item : 0);
        const int *request = proposals + row * ANNOUNCEMENT_WORDS;
        bool ask = offset + item < count &&
                   (request[ANN_KIND] == ANN_KIND_ACTIVATE ||
                       (request[ANN_KIND] == ANN_KIND_CAST &&
                           (request[ANN_BEHOLD_SLOT] || request[ANN_SACRIFICE_SLOT] ||
                               request[ANN_DISCARD_SLOT])));
        requested[game] |= ask;
        selected_players[game * tile + item] = offset + item < count ? players[row] : 0;
        for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
            selected[(game * tile + item) * ANNOUNCEMENT_WORDS + word] = ask ? request[word] : 0;
        }
    }
}

extern "C" __global__ void policy_mana_route_mask(const int *outcomes, signed char *allowed,
    int *errors, int games, int count, int tile, int routes, int offset) {
    int row = blockIdx.x * blockDim.x + threadIdx.x;
    if (row >= games * tile) {
        return;
    }
    int game = row / tile, item = row % tile;
    if (offset + item >= count) {
        return;
    }
    int destination = game * count + offset + item;
    errors[destination] = 0;
    for (int route = 0; route < routes; ++route) {
        const int *outcome = outcomes + ((long long)row * routes + route) * 3;
        int error = outcome[1];
        int value = outcome[0] && !error ? 1 : error == ERR_COMMAND || error == ERR_STALE ? 0 : -1;
        allowed[(long long)destination * routes + route] = value;
        if (value < 0 && error && !errors[destination]) {
            errors[destination] = error;
        }
    }
}

extern "C" __global__ void policy_mana_retain(const int *proposals, const int *native_cost,
    int *costs, const int *math, const int *units, const int *candidate,
    const int *candidate_payments, const int *candidate_rms, const int *native, int *witnesses,
    int *payments, int *rms, int *outcomes, int *admissions, int *retry_routes, int *excluded,
    int rows, int count, int attempt) {
    int row = blockIdx.x * blockDim.x + threadIdx.x;
    if (row >= rows) {
        return;
    }
    if (!attempt) {
        admissions[row] = 0;
        for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
            witnesses[row * ANNOUNCEMENT_WORDS + word] = 0;
        }
        outcomes[row * 3] = 0;
        // A refused native proposal has no funding claim, but its exact error
        // must survive. Dropping COMMAND/STALE while retaining M_ERROR turns a
        // definitive refusal into a spurious downstream coverage fault.
        outcomes[row * 3 + 1] = native_cost[row * 3] ? 0 : native_cost[row * 3 + 1];
        outcomes[row * 3 + 2] = native_cost[row * 3 + 2];
        for (int unit = 0; unit < BF_UNITS; ++unit) {
            retry_routes[row * BF_UNITS + unit] = -1;
        }
        if (math[row * 3] == BF_CANDIDATE) {
            int used = 0;
            for (int unit = 0; unit < BF_UNITS; ++unit) {
                int route = units[(row * BF_UNITS + unit) * BF_UNIT_WORDS + 1];
                bool seen = route < 0;
                for (int prior = 0; prior < used; ++prior) {
                    seen |= retry_routes[row * BF_UNITS + prior] == route;
                }
                if (!seen) {
                    retry_routes[row * BF_UNITS + used++] = route;
                }
            }
        }
    }
    if ((attempt && !costs[row * 3]) || admissions[row] == 1 ||
        !proposals[row * ANNOUNCEMENT_WORDS + ANN_KIND]) {
        return;
    }
    if (!native_cost[row * 3]) {
        return;
    }
    if (math[row * 3] == BF_CANDIDATE && native[row * 3] && !native[row * 3 + 1]) {
        admissions[row] = 1;
        for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
            witnesses[row * ANNOUNCEMENT_WORDS + word] = candidate[row * ANNOUNCEMENT_WORDS + word];
        }
        for (int word = 0; word < BF_UNITS * PAYMENT_SOURCE_WORDS; ++word) {
            payments[row * BF_UNITS * PAYMENT_SOURCE_WORDS + word] =
                candidate_payments[row * BF_UNITS * PAYMENT_SOURCE_WORDS + word];
        }
        for (int word = 0; word < RESTRICTED_MANA_LOTS * RESTRICTED_SPEND_WORDS; ++word) {
            rms[row * RESTRICTED_MANA_LOTS * RESTRICTED_SPEND_WORDS + word] =
                candidate_rms[row * RESTRICTED_MANA_LOTS * RESTRICTED_SPEND_WORDS + word];
        }
        for (int word = 0; word < 3; ++word) {
            outcomes[row * 3 + word] = native[row * 3 + word];
        }
        costs[row * 3] = 0;
        return;
    }
    // A refused native witness or heuristic route exclusion never proves NO_MATCH.
    if (attempt || math[row * 3] != BF_NO_MATCH) {
        admissions[row] = -1;
    }
    excluded[row] = attempt < BF_UNITS ? retry_routes[row * BF_UNITS + attempt] : -1;
    if (excluded[row] < 0 || (!attempt && math[row * 3] == BF_NO_MATCH)) {
        costs[row * 3] = 0;
    }
}

extern "C" __global__ void policy_mana_admission_guard(const int *headers, const int *all_objects,
    const int *all_stack, const int *proposals, const int *players, const int *native,
    const int *admissions, int *all_meta, int games, int count, int slots) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    const int *h = headers + game * HEADER_WORDS;
    // Existing component menus defer revalidation while their actual BEGIN or
    // continuing command is queued. Its pre-command native query is not a new
    // admission boundary and cannot invalidate the selected constructor.
    if (h[H_COMMAND] != h[H_COMMAND_COUNT]) {
        return;
    }
    bool resolution = policy_resolution_cast_kind(h);
    if (h[H_MODE] != M_PRIORITY && !resolution) {
        return;
    }
    int *meta = all_meta + game * PM_WORDS;
    if (meta[PM_ERROR]) {
        return;
    }
    const int *objects = all_objects + (long long)game * slots * OBJECT_WORDS;
    if (resolution &&
        !policy_resolution_cast_shape(h, objects, all_stack + game * QUEUE * FRAME_WORDS, slots)) {
        policy_fault(meta, 9002);
        return;
    }
    for (int item = 0; item < count; ++item) {
        int row = game * count + item;
        const int *request = proposals + row * ANNOUNCEMENT_WORDS;
        if (!request[ANN_KIND]) {
            continue;
        }
        const int *outcome = native + row * 3;
        if (resolution && outcome[0]) {
            int source = request[ANN_SLOT];
            // Native preflight and the complete native certificate own legality.
            // This guard binds their result to this actual pending source/actor;
            // unrelated OBJECT_CHOICE windows never acquire CAST coverage.
            if (players[row] != h[H_CHOICE_PLAYER] || request[ANN_KIND] != ANN_KIND_CAST ||
                source <= 0 || source >= slots ||
                !policy_resolution_cast_source(h, objects + source * OBJECT_WORDS, source) ||
                objects[source * OBJECT_WORDS + F_INCARNATION] != request[ANN_INCARNATION]) {
                policy_fault(meta, 9002);
                return;
            }
        }
        if (admissions[row] < 0 ||
            (!outcome[0] && outcome[1] && outcome[1] != ERR_COMMAND && outcome[1] != ERR_STALE)) {
            policy_fault(meta, 9008);
            return;
        }
    }
}
