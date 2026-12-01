// Static proposal coverage is generated from the CPU inventory field list.
// All dynamic legality belongs to ordinary, non-staged native preflight.
__device__ bool policy_activation_profile(const int *profile) {
    return profile[ACTIVATION_IMPLEMENTED] && profile[ACTIVATION_ABILITY] > 0 &&
           POLICY_ACTIVATION_ORIGIN_SUPPORTED(profile) && !POLICY_ACTIVATION_EXCLUDED(profile);
}

__device__ bool policy_live_grant_profile(const int *profile) {
    return profile[ACTIVATION_IMPLEMENTED] && profile[ACTIVATION_ABILITY] > 0 &&
           profile[ACTIVATION_GRANTING_ABILITY] && profile[ACTIVATION_ZONE] == Z_BATTLEFIELD &&
           POLICY_ACTIVATION_ORIGIN_SUPPORTED(profile) && !POLICY_LIVE_GRANT_EXCLUDED(profile);
}

extern "C" __global__ void policy_activation_requests(const int *all_headers,
    const int *all_objects, const int *activations, int activation_count, int *all_meta,
    int *all_requests, int *all_players, int *all_sources, int *all_lease,
    const int *all_grant_requests, const int *all_grant_profiles, int games, int slots) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    const int *header = all_headers + game * HEADER_WORDS;
    const int *objects = all_objects + (long long)game * slots * OBJECT_WORDS;
    int *meta = all_meta + game * PM_WORDS;
    int *lease = all_lease + game * PA_LEASE_WORDS;
    int *requests = all_requests + game * POLICY_OFFERS * ANNOUNCEMENT_WORDS;
    int *players = all_players + game * POLICY_OFFERS;
    int *sources = all_sources + game * POLICY_OFFERS * PA_SOURCE_WORDS;
    if (header[H_MODE] != M_PRIORITY || header[H_COMMAND] != header[H_COMMAND_COUNT] ||
        meta[PM_ERROR] || meta[PM_MODE] != PMODE_PRIORITY || meta[PM_STATUS] != 1) {
        return;
    }
    if (lease[PA_REQUEST] == meta[PM_REQUEST] && lease[PA_STEPS] == header[H_STEPS] &&
        lease[PA_ACTOR] == meta[PM_ACTOR]) {
        // Keep the frozen source lifetimes even if prepare is called repeatedly.
        return;
    }
    for (int row = 0; row < POLICY_OFFERS; ++row) {
        for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
            requests[row * ANNOUNCEMENT_WORDS + word] = 0;
        }
        players[row] = meta[PM_ACTOR];
    }
    lease[PA_REQUEST] = meta[PM_REQUEST];
    lease[PA_STEPS] = header[H_STEPS];
    lease[PA_ACTOR] = meta[PM_ACTOR];
    lease[PA_COUNT] = lease[PA_APPENDED] = lease[PA_TARGETING] = 0;
    lease[PA_SELECTED] = -1;
    lease[PA_TARGET_REQUEST] = 0;
    lease[PA_COMPONENT_SELECTED] = -1;
    lease[PA_COMPONENT_ROLE] = 0;
    lease[PA_ADMITTING] = 1;
    for (int slot = 1; slot < slots; ++slot) {
        const int *object = objects + slot * OBJECT_WORDS;
        if (!POLICY_ACTIVATION_SOURCE_ZONE(object[F_ZONE]) ||
            (object[F_ZONE] == Z_BATTLEFIELD ? object[F_CONTROLLER] : object[F_OWNER]) !=
                meta[PM_ACTOR] ||
            object[F_DEFINITION] <= 0) {
            continue;
        }
        for (int index = 0; index < activation_count; ++index) {
            const int *profile = activations + index * ACTIVATION_WORDS;
            if (profile[ACTIVATION_DEFINITION] != object[F_DEFINITION] ||
                profile[ACTIVATION_ZONE] != object[F_ZONE] || !policy_activation_profile(profile)) {
                continue;
            }
            int row = lease[PA_COUNT];
            if (row == POLICY_OFFERS) {
                // No truncation of the proposal domain or its legal subset.
                policy_fault(meta, 9008);
                return;
            }
            int *request = requests + row * ANNOUNCEMENT_WORDS;
            request[ANN_KIND] = ANN_KIND_ACTIVATE;
            request[ANN_SLOT] = slot;
            request[ANN_INCARNATION] = object[F_INCARNATION];
            request[ANN_ABILITY] = profile[ACTIVATION_ABILITY];
            request[ANN_MANA_CHOICE] = -1;
            sources[row * PA_SOURCE_WORDS + PA_SOURCE_DEFINITION] = object[F_DEFINITION];
            sources[row * PA_SOURCE_WORDS + PA_SOURCE_PROFILE] = index;
            ++lease[PA_COUNT];
        }
    }
    const int *grant_profiles = all_grant_profiles + game * POLICY_OFFERS * 3;
    if (grant_profiles[1]) {
        policy_fault(meta, grant_profiles[1] == ERR_CAPACITY ? 9008 : 9007);
        return;
    }
    for (int grant = 0; grant < POLICY_OFFERS; ++grant) {
        int index = grant_profiles[grant * 3] - 1;
        if (index < 0) {
            continue;
        }
        if (index >= activation_count) {
            policy_fault(meta, 9002);
            return;
        }
        const int *profile = activations + index * ACTIVATION_WORDS;
        if (!policy_live_grant_profile(profile)) {
            continue;
        }
        int row = lease[PA_COUNT];
        if (row == POLICY_OFFERS) {
            policy_fault(meta, 9008);
            return;
        }
        const int *grant_request =
            all_grant_requests + (game * POLICY_OFFERS + grant) * ANNOUNCEMENT_WORDS;
        int slot = grant_request[ANN_SLOT];
        if (slot <= 0 || slot >= slots ||
            grant_request[ANN_ABILITY] != profile[ACTIVATION_ABILITY]) {
            policy_fault(meta, 9002);
            return;
        }
        for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
            requests[row * ANNOUNCEMENT_WORDS + word] = grant_request[word];
        }
        sources[row * PA_SOURCE_WORDS + PA_SOURCE_DEFINITION] =
            objects[slot * OBJECT_WORDS + F_DEFINITION];
        sources[row * PA_SOURCE_WORDS + PA_SOURCE_PROFILE] = index;
        ++lease[PA_COUNT];
    }
}

// This is a frozen source binding, not a policy-side legality predicate.
__device__ bool policy_activation_binding(const int *objects, const int *activations,
    int activation_count, const int *request, const int *source, int actor, int slots) {
    int slot = request[ANN_SLOT], index = source[PA_SOURCE_PROFILE];
    if (slot <= 0 || slot >= slots || index < 0 || index >= activation_count) {
        return false;
    }
    const int *object = objects + slot * OBJECT_WORDS;
    const int *profile = activations + index * ACTIVATION_WORDS;
    return request[ANN_KIND] == ANN_KIND_ACTIVATE &&
           object[F_INCARNATION] == request[ANN_INCARNATION] &&
           object[F_DEFINITION] == source[PA_SOURCE_DEFINITION] &&
           (object[F_ZONE] == Z_BATTLEFIELD ? object[F_CONTROLLER] : object[F_OWNER]) == actor &&
           object[F_ZONE] == profile[ACTIVATION_ZONE] &&
           profile[ACTIVATION_ABILITY] == request[ANN_ABILITY] &&
           (profile[ACTIVATION_GRANTING_ABILITY]
                   ? policy_live_grant_profile(profile)
                   : profile[ACTIVATION_DEFINITION] == object[F_DEFINITION] &&
                         policy_activation_profile(profile));
}

extern "C" __global__ void policy_activation_menu(const int *all_headers, const int *all_objects,
    const int *activations, int activation_count, const int *all_requests, const int *all_sources,
    const int *all_outcomes, const int *all_target_outcomes, int *all_domain, int *all_lease,
    int *all_meta, int *all_offers, int games, int slots) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    const int *header = all_headers + game * HEADER_WORDS;
    const int *objects = all_objects + (long long)game * slots * OBJECT_WORDS;
    int *meta = all_meta + game * PM_WORDS;
    int *lease = all_lease + game * PA_LEASE_WORDS;
    if (meta[PM_ERROR] || header[H_COMMAND] != header[H_COMMAND_COUNT]) {
        return;
    }
    int *offers = all_offers + game * POLICY_OFFERS * 3;
    if (lease[PA_TARGETING]) {
        int row = lease[PA_SELECTED];
        bool x_choice = lease[PA_TARGETING] == 3;
        if (header[H_MODE] != M_PRIORITY ||
            meta[PM_MODE] != (x_choice ? PMODE_LOYALTY_X : PMODE_ACTIVATION_TARGET) ||
            meta[PM_REQUEST] != lease[PA_TARGET_REQUEST] || header[H_STEPS] != lease[PA_STEPS] ||
            header[H_PRIORITY] != lease[PA_ACTOR] || meta[PM_ACTOR] != lease[PA_ACTOR] ||
            header[H_TURN] != meta[PM_TURN] || header[H_TURN_STEP] != meta[PM_STEP] || row < 0 ||
            row >= lease[PA_COUNT] ||
            !policy_activation_binding(objects, activations, activation_count,
                all_requests + (game * POLICY_OFFERS + row) * ANNOUNCEMENT_WORDS,
                all_sources + (game * POLICY_OFFERS + row) * PA_SOURCE_WORDS, meta[PM_ACTOR],
                slots)) {
            policy_fault(meta, 9002);
            return;
        }
        int count = 0;
        int *domain = all_domain + game * PA_DOMAIN_ROWS(slots) * PA_DOMAIN_WORDS;
        for (int candidate = 0; candidate < (x_choice ? POLICY_OFFERS : slots + PLAYER_COUNT);
            ++candidate) {
            const int *outcome =
                all_target_outcomes + (game * PA_DOMAIN_ROWS(slots) + candidate) * 3;
            int target =
                candidate < slots ? candidate : TARGET_SELECTION_PLAYER0 - (candidate - slots);
            int incarnation =
                !x_choice && target > 0 ? objects[target * OBJECT_WORDS + F_INCARNATION] : 0;
            int *entry = domain + candidate * PA_DOMAIN_WORDS;
            // A recycled target is stale even when its replacement has unknown
            // characteristics and the fresh query cannot yet evaluate it.
            if (meta[PM_OFFER_COUNT] && entry[PA_DOMAIN_ACCEPTED] &&
                entry[PA_DOMAIN_INCARNATION] != incarnation) {
                policy_fault(meta, 9002);
                return;
            }
            if (!outcome[0] &&
                ((outcome[1] && outcome[1] != ERR_COMMAND && outcome[1] != ERR_STALE) ||
                    (!outcome[1] && outcome[2] != header[H_MODE]))) {
                policy_fault(meta, 9007);
                return;
            }
            if (meta[PM_OFFER_COUNT] &&
                (entry[PA_DOMAIN_ACCEPTED] != outcome[0] ||
                    (outcome[0] && entry[PA_DOMAIN_INCARNATION] != incarnation))) {
                policy_fault(meta, 9002);
                return;
            }
            entry[PA_DOMAIN_ACCEPTED] = outcome[0];
            entry[PA_DOMAIN_INCARNATION] = incarnation;
            if (!outcome[0]) {
                continue;
            }
            if (count == POLICY_OFFERS) {
                policy_fault(meta, 9008);
                return;
            }
            offers[count * 3] = x_choice ? PF_SELECT : target ? PF_TARGET : PF_DECLINE;
            offers[count * 3 + 1] =
                x_choice
                    ? all_requests[(game * POLICY_OFFERS + row) * ANNOUNCEMENT_WORDS + ANN_SLOT]
                    : target;
            offers[count * 3 + 2] = x_choice ? candidate : incarnation;
            ++count;
        }
        if (!count) {
            policy_fault(meta, 9010);
            return;
        }
        meta[PM_OFFER_COUNT] = count;
        meta[PM_STATUS] = 1;
        return;
    }
    if (header[H_MODE] != M_PRIORITY || meta[PM_MODE] != PMODE_PRIORITY || meta[PM_STATUS] != 1 ||
        lease[PA_REQUEST] != meta[PM_REQUEST] || lease[PA_STEPS] != header[H_STEPS] ||
        lease[PA_ACTOR] != meta[PM_ACTOR] || lease[PA_APPENDED]) {
        return;
    }
    int count = meta[PM_OFFER_COUNT];
    for (int row = 0; row < lease[PA_COUNT]; ++row) {
        const int *request = all_requests + (game * POLICY_OFFERS + row) * ANNOUNCEMENT_WORDS;
        const int *outcome = all_outcomes + (game * POLICY_OFFERS + row) * 3;
        if (outcome[0]) {
            if (count == POLICY_OFFERS) {
                policy_fault(meta, 9008);
                return;
            }
            offers[count * 3] = PF_ACTIVATE;
            offers[count * 3 + 1] = request[ANN_SLOT];
            offers[count * 3 + 2] = request[ANN_ABILITY];
            ++count;
        } else if ((outcome[1] && outcome[1] != ERR_COMMAND && outcome[1] != ERR_STALE) ||
                   (!outcome[1] && outcome[2] != header[H_MODE])) {
            policy_fault(meta, 9007);
            return;
        }
    }
    meta[PM_OFFER_COUNT] = count;
    lease[PA_APPENDED] = 1;
    lease[PA_ADMITTING] = 0;
}

// Consecutive records words are constructor-owned projection context only:
// chosen X, component stage, actual primary target, shape bits(pair1/variable2).
__device__ void policy_activation_component(int *meta, int *lease, int *record, int row, int stage,
    const int *request, const int *profile) {
    lease[PA_TARGETING] = stage;
    lease[PA_SELECTED] = lease[PA_COMPONENT_SELECTED] = row;
    lease[PA_COMPONENT_ROLE] = stage == 3 ? 2 : stage - 1;
    lease[PA_ADMITTING] = 0;
    meta[PM_MODE] = stage == 3 ? PMODE_LOYALTY_X : PMODE_ACTIVATION_TARGET;
    meta[PM_CURSOR] = request[ANN_SLOT];
    meta[PM_STATUS] = 1;
    meta[PM_OFFER_COUNT] = 0;
    record[PA_CONTEXT_CHOSEN_X] = request[ANN_CHOSEN_X];
    record[PA_CONTEXT_COMPONENT] = stage;
    record[PA_CONTEXT_PRIMARY] = request[ANN_TARGET];
    record[PA_CONTEXT_SHAPE] =
        PA_SHAPE_PAIR * int(profile[ACTIVATION_SECONDARY_TARGET_FILTER] != 0) +
        PA_SHAPE_VARIABLE * int(profile[ACTIVATION_VARIABLE_LOYALTY] != 0);
    lease[PA_TARGET_REQUEST] = ++meta[PM_REQUEST];
    ++meta[PM_DECISION_ID];
    ++meta[PM_SEMANTIC_DECISIONS];
}

__device__ void policy_activation_select(int *header, const int *objects, const int *activations,
    int activation_count, int *meta, const int *handle, int *requests, const int *sources,
    int *record, int *lease, const int *domain, int *announcements, int *command, int slots) {
    int stage = lease[PA_TARGETING];
    if ((stage ? lease[PA_TARGET_REQUEST] : lease[PA_REQUEST]) != meta[PM_REQUEST] ||
        lease[PA_STEPS] != header[H_STEPS] || lease[PA_ACTOR] != meta[PM_ACTOR] ||
        header[H_PRIORITY] != meta[PM_ACTOR] || !lease[PA_APPENDED] || stage < 0 || stage > 3) {
        policy_fault(meta, 9002);
        return;
    }
    for (int row = 0; row < lease[PA_COUNT]; ++row) {
        int *request = requests + row * ANNOUNCEMENT_WORDS;
        if (stage ? row != lease[PA_SELECTED]
                  : request[ANN_SLOT] != handle[3] || request[ANN_ABILITY] != handle[4]) {
            continue;
        }
        const int *source = sources + row * PA_SOURCE_WORDS;
        if (!policy_activation_binding(
                objects, activations, activation_count, request, source, meta[PM_ACTOR], slots)) {
            policy_fault(meta, 9002);
            return;
        }
        const int *profile = activations + source[PA_SOURCE_PROFILE] * ACTIVATION_WORDS;
        if (!stage) {
            if (profile[ACTIVATION_VARIABLE_LOYALTY]) {
                // Keep the complete X0..255 offer capacity.
                // Larger native loyalty is explicit capacity, never truncation.
                if (objects[request[ANN_SLOT] * OBJECT_WORDS + F_LOYALTY] >= POLICY_OFFERS) {
                    policy_fault(meta, 9008);
                    return;
                }
                request[ANN_CHOSEN_X] = 0;
                policy_activation_component(meta, lease, record, row, 3, request, profile);
                return;
            }
            if (profile[ACTIVATION_TARGET_FILTER] || profile[ACTIVATION_SECONDARY_TARGET_FILTER]) {
                policy_activation_component(meta, lease, record, row, 1, request, profile);
                return;
            }
        } else if (stage == 3) {
            int chosen = handle[4];
            if (!profile[ACTIVATION_VARIABLE_LOYALTY] || handle[2] != PF_SELECT ||
                handle[3] != request[ANN_SLOT] || chosen < 0 || chosen >= POLICY_OFFERS ||
                !domain[chosen * PA_DOMAIN_WORDS + PA_DOMAIN_ACCEPTED]) {
                policy_fault(meta, 9002);
                return;
            }
            request[ANN_CHOSEN_X] = chosen;
            ++meta[PM_COMPONENTS];
            if (profile[ACTIVATION_TARGET_FILTER]) {
                policy_activation_component(meta, lease, record, row, 1, request, profile);
                return;
            }
        } else {
            int target = handle[3];
            int candidate = target >= 0 && target < slots        ? target
                            : target == TARGET_SELECTION_PLAYER0 ? slots
                            : target == TARGET_SELECTION_PLAYER1 ? slots + 1
                                                                 : -1;
            if ((handle[2] != PF_TARGET && handle[2] != PF_DECLINE) || candidate < 0 ||
                (handle[2] == PF_DECLINE) != (target == 0) ||
                !domain[candidate * PA_DOMAIN_WORDS + PA_DOMAIN_ACCEPTED] ||
                domain[candidate * PA_DOMAIN_WORDS + PA_DOMAIN_INCARNATION] != handle[4] ||
                (target > 0 && objects[target * OBJECT_WORDS + F_INCARNATION] != handle[4])) {
                policy_fault(meta, 9002);
                return;
            }
            int field = stage == 2 ? ANN_SECONDARY_TARGET : ANN_TARGET;
            int lifetime = stage == 2 ? ANN_SECONDARY_TARGET_INCARNATION : ANN_TARGET_INCARNATION;
            request[field] = target;
            request[lifetime] = handle[4];
            ++meta[PM_COMPONENTS];
            if (stage == 1 && profile[ACTIVATION_SECONDARY_TARGET_FILTER]) {
                policy_activation_component(meta, lease, record, row, 2, request, profile);
                return;
            }
        }
        for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
            announcements[word] = request[word];
        }
        lease[PA_TARGETING] = 0;
        lease[PA_SELECTED] = lease[PA_COMPONENT_SELECTED] = -1;
        meta[PM_MODE] = 0;
        header[H_ANNOUNCEMENT_COUNT] = 1;
        command[0] = CMD_ANNOUNCE;
        command[1] = 0;
        command[2] = meta[PM_ACTOR];
        command[3] = command[4] = 0;
        header[H_COMMAND] = 0;
        header[H_COMMAND_COUNT] = 1;
        meta[PM_STATUS] = meta[PM_OFFER_COUNT] = 0;
        ++meta[PM_REQUEST];
        ++meta[PM_SEMANTIC_DECISIONS];
        return;
    }
    policy_fault(meta, 9002);
}
