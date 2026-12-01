// Exact current printed-X cohort. X0 is an existence witness only: all four
// have X-independent cast targeting and monotonically increasing ordinary costs.
// Actual X is selected independently before actual primary target and payment.
__device__ bool policy_spell_x_prefix(const int *h, const int *objects, const int *meta,
    const int *requests, const int *bindings, const int *lease, const int *state, int slots) {
    int row = state[CP_SELECTED_REQUEST], slot = state[CP_SOURCE];
    if (!policy_cast_window(h) || h[H_COMMAND] != h[H_COMMAND_COUNT] ||
        meta[PM_MODE] != PMODE_CAST_X || meta[PM_STATUS] != 1 || state[CP_TARGETING] != 4 ||
        state[CP_KIND] != ANN_KIND_CAST || slot <= 0 || slot >= slots || row < 0 ||
        row >= lease[AL_COUNT] || row >= POLICY_OFFERS || !lease[AL_PREPARED] ||
        lease[AL_REQUEST] != state[CP_COST_REQUEST] || lease[AL_STEPS] != h[H_STEPS] ||
        lease[AL_ACTOR] != meta[PM_ACTOR] || state[CP_ACTOR] != meta[PM_ACTOR] ||
        state[CP_MENU_REQUEST] != meta[PM_REQUEST] || state[CP_MENU_STEPS] != h[H_STEPS] ||
        policy_cast_actor(h) != meta[PM_ACTOR] || h[H_STEPS] != meta[PM_BOUNDARY_STEPS] ||
        h[H_TURN] != meta[PM_TURN] || h[H_TURN_STEP] != meta[PM_STEP]) {
        return false;
    }
    const int *request = requests + row * ANNOUNCEMENT_WORDS;
    const int *binding = bindings + row * AB_WORDS;
    return request[ANN_KIND] == ANN_KIND_CAST && request[ANN_SLOT] == slot &&
           request[ANN_INCARNATION] == state[CP_SOURCE_INCARNATION] && request[ANN_ABILITY] == 0 &&
           request[ANN_CHOSEN_X] == 0 && binding[AB_DEFINITION] == state[CP_DEFINITION] &&
           binding[AB_ADMITTED] && policy_spell_x_definition(state[CP_DEFINITION]) &&
           policy_announcement_binding(
               objects, nullptr, 0, request, binding, meta[PM_ACTOR], slots);
}

extern "C" __global__ void policy_spell_x_requests(const int *headers, const int *root_requests,
    const int *root_bindings, const int *states, const int *all_meta, int *requests, int *players,
    int *bindings, int *requested, int games) {
    int row = blockIdx.x * blockDim.x + threadIdx.x;
    if (row >= games * (POLICY_OFFERS + 1)) {
        return;
    }
    int game = row / (POLICY_OFFERS + 1), x = row % (POLICY_OFFERS + 1);
    const int *state = states + game * CP_WORDS;
    const int *meta = all_meta + game * PM_WORDS;
    int selected = state[CP_SELECTED_REQUEST];
    bool active = !meta[PM_ERROR] && meta[PM_MODE] == PMODE_CAST_X && state[CP_TARGETING] == 4 &&
                  selected >= 0 && selected < POLICY_OFFERS &&
                  policy_cast_window(headers + game * HEADER_WORDS);
    if (!x) {
        requested[game] = active;
    }
    if (!active) {
        requests[row * ANNOUNCEMENT_WORDS + ANN_KIND] = 0;
        return;
    }
    const int *original = root_requests + (game * POLICY_OFFERS + selected) * ANNOUNCEMENT_WORDS;
    for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
        requests[row * ANNOUNCEMENT_WORDS + word] = original[word];
    }
    requests[row * ANNOUNCEMENT_WORDS + ANN_CHOSEN_X] = x;
    // Native target scan supplies a provisional witness independently for X.
    requests[row * ANNOUNCEMENT_WORDS + ANN_TARGET] = 0;
    requests[row * ANNOUNCEMENT_WORDS + ANN_TARGET_INCARNATION] = 0;
    players[row] = state[CP_ACTOR];
    for (int word = 0; word < AB_WORDS; ++word) {
        bindings[row * AB_WORDS + word] =
            root_bindings[(game * POLICY_OFFERS + selected) * AB_WORDS + word];
    }
}

extern "C" __global__ void policy_spell_x_menu(const int *headers, const int *all_objects,
    const int *activations, int activation_count, const int *all_lots, const int *all_effects,
    const int *coverage, const int *all_requests, const int *all_bindings, const int *all_lease,
    const int *all_states, const int *native, const int *funded, const int *admissions,
    int *all_meta, int *all_offers, int games, int slots) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    int *meta = all_meta + game * PM_WORDS;
    if (meta[PM_ERROR] || meta[PM_MODE] != PMODE_CAST_X) {
        return;
    }
    const int *h = headers + game * HEADER_WORDS;
    // Selection may already have queued our native BEGIN. Observing that
    // pending transport is valid; source/domain revalidation resumes only
    // after the command executes, as in the shared cast/payment menu.
    if (h[H_COMMAND] != h[H_COMMAND_COUNT]) {
        return;
    }
    const int *objects = all_objects + (long long)game * slots * OBJECT_WORDS;
    const int *state = all_states + game * CP_WORDS;
    if (!policy_spell_x_prefix(h, objects, meta,
            all_requests + game * POLICY_OFFERS * ANNOUNCEMENT_WORDS,
            all_bindings + game * POLICY_OFFERS * AB_WORDS, all_lease + game * AL_WORDS, state,
            slots)) {
        policy_fault(meta, 9002);
        return;
    }
    // Every candidate and the overflow probe now use exact emitted bundles,
    // native consumption/lot permissions and a full ordinary native certificate.
    int count = 0;
    int *offers = all_offers + game * POLICY_OFFERS * 3;
    for (int x = 0; x <= POLICY_OFFERS; ++x) {
        int row = game * (POLICY_OFFERS + 1) + x;
        const int *outcome = native + row * 3;
        const int *complete = funded + row * 3;
        if (admissions[row] < 0 ||
            (!outcome[0] && ((outcome[1] && outcome[1] != ERR_COMMAND && outcome[1] != ERR_STALE) ||
                                (!outcome[1] && outcome[2] != h[H_MODE]))) ||
            (!complete[0] &&
                ((complete[1] && complete[1] != ERR_COMMAND && complete[1] != ERR_STALE) ||
                    (!complete[1] && complete[2] != h[H_MODE])))) {
            policy_fault(meta, 9008);
            return;
        }
        if (!complete[0]) {
            continue;
        }
        // For this fixed generic one-X cohort, failure of X256 funding bounds
        // every larger X. A funded boundary is explicit capacity, never omission.
        if (x == POLICY_OFFERS || count == POLICY_OFFERS) {
            policy_fault(meta, 9008);
            return;
        }
        int values[3] = {PF_SELECT, state[CP_SOURCE], x};
        for (int word = 0; word < 3; ++word) {
            if (meta[PM_OFFER_COUNT] &&
                (count >= meta[PM_OFFER_COUNT] || offers[count * 3 + word] != values[word])) {
                policy_fault(meta, 9002);
                return;
            }
            offers[count * 3 + word] = values[word];
        }
        ++count;
    }
    if (!count || (meta[PM_OFFER_COUNT] && meta[PM_OFFER_COUNT] != count)) {
        policy_fault(meta, 9002);
        return;
    }
    meta[PM_OFFER_COUNT] = count;
}

__device__ bool policy_spell_x_select(int *h, const int *objects, int *meta, const int *handle,
    int *requests, const bool *targeted, const int *bindings, const int *lease, const int *funded,
    int *state, int *announcements, int *command, int slots) {
    if (meta[PM_MODE] != PMODE_CAST_X) {
        int slot = handle[3];
        if (!policy_cast_root_mode(meta[PM_MODE]) || handle[2] != PF_CAST || handle[4] ||
            slot <= 0 || slot >= slots ||
            !policy_spell_x_definition(objects[slot * OBJECT_WORDS + F_DEFINITION])) {
            return false;
        }
        if (policy_resolution_cast_kind(h) &&
            h[H_CHOICE_KIND] == CHOICE_KIND_RESOLUTION_COPY_CAST) {
            return false; // Native free-base permission fixes X=0; no model X choice.
        }
        int selected = -1;
        for (int row = 0; row < lease[AL_COUNT] && row < POLICY_OFFERS; ++row) {
            const int *request = requests + row * ANNOUNCEMENT_WORDS;
            if (request[ANN_KIND] == ANN_KIND_CAST && request[ANN_SLOT] == slot &&
                !request[ANN_ABILITY] && bindings[row * AB_WORDS + AB_ADMITTED]) {
                if (selected >= 0) {
                    policy_fault(meta, 9002);
                    return true;
                }
                selected = row;
            }
        }
        if (selected < 0 || lease[AL_COUNT] > POLICY_OFFERS || !lease[AL_PREPARED] ||
            lease[AL_REQUEST] != meta[PM_REQUEST] || lease[AL_STEPS] != h[H_STEPS] ||
            lease[AL_ACTOR] != meta[PM_ACTOR] || !bindings[selected * AB_WORDS + AB_ADMITTED] ||
            !policy_announcement_binding(objects, nullptr, 0,
                requests + selected * ANNOUNCEMENT_WORDS, bindings + selected * AB_WORDS,
                meta[PM_ACTOR], slots)) {
            policy_fault(meta, 9002);
            return true;
        }
        state[CP_SOURCE] = slot;
        state[CP_SOURCE_INCARNATION] = objects[slot * OBJECT_WORDS + F_INCARNATION];
        state[CP_DEFINITION] = objects[slot * OBJECT_WORDS + F_DEFINITION];
        state[CP_KIND] = ANN_KIND_CAST;
        state[CP_ACTOR] = meta[PM_ACTOR];
        state[CP_ABILITY] = 0;
        state[CP_PROFILE] = bindings[selected * AB_WORDS + AB_PROFILE];
        state[CP_SELECTED_REQUEST] = selected;
        state[CP_COST_REQUEST] = lease[AL_REQUEST];
        state[CP_TARGETING] = 4;
        state[CP_DIRTY] = 1;
        state[CP_MENU_STEPS] = h[H_STEPS];
        state[CP_MENU_REQUEST] = ++meta[PM_REQUEST];
        meta[PM_MODE] = PMODE_CAST_X;
        meta[PM_CURSOR] = slot;
        meta[PM_OFFER_COUNT] = 0;
        ++meta[PM_DECISION_ID];
        ++meta[PM_SEMANTIC_DECISIONS];
        return true;
    }
    int x = handle[4];
    if (!policy_spell_x_prefix(h, objects, meta, requests, bindings, lease, state, slots) ||
        handle[2] != PF_SELECT || handle[3] != state[CP_SOURCE] || x < 0 || x >= POLICY_OFFERS ||
        !funded[x * 3]) {
        policy_fault(meta, 9002);
        return true;
    }
    int selected = state[CP_SELECTED_REQUEST];
    int *proposal = requests + selected * ANNOUNCEMENT_WORDS;
    proposal[ANN_CHOSEN_X] = x;
    ++meta[PM_COMPONENTS];
    if (targeted[selected]) {
        state[CP_TARGETING] = 1;
        state[CP_TARGET_ROLE] = state[CP_TARGET_FROZEN_ROLES] = 0;
        meta[PM_MODE] = PMODE_CAST_TARGET;
        meta[PM_OFFER_COUNT] = 0;
        state[CP_MENU_REQUEST] = ++meta[PM_REQUEST];
        ++meta[PM_DECISION_ID];
        ++meta[PM_SEMANTIC_DECISIONS];
        return true;
    }
    for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
        announcements[word] = proposal[word];
    }
    state[CP_TARGETING] = 0;
    policy_bind_announcement(h, meta, proposal, bindings + selected * AB_WORDS, state);
    policy_cast_command(h, meta, command, CMD_BEGIN_ANNOUNCEMENT, meta[PM_ACTOR]);
    ++meta[PM_REQUEST];
    ++meta[PM_SEMANTIC_DECISIONS];
    return true;
}
