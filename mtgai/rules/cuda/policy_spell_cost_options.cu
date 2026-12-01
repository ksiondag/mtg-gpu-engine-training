// Model-owned cost components over individually native-funded finite proposals.
// Stages:0 exact base/flashback option;1..5 printed WUBRG two-brid;6 replicate.
__device__ bool policy_spell_cost_prefix(const int *h, const int *objects, const int *meta,
    const int *requests, const int *bindings, const int *lease, const int *state, int slots) {
    int row = state[CP_SELECTED_REQUEST], slot = state[CP_SOURCE];
    if (!policy_cast_window(h) || h[H_COMMAND] != h[H_COMMAND_COUNT] ||
        (meta[PM_MODE] != PMODE_SPELL_COST && meta[PM_MODE] != PMODE_HYBRID_CHOOSE) ||
        meta[PM_STATUS] != 1 || state[CP_TARGETING] != 5 || state[CP_KIND] != ANN_KIND_CAST ||
        state[CP_COST_STAGE] < 0 || state[CP_COST_STAGE] > 6 || slot <= 0 || slot >= slots ||
        row < 0 || row >= lease[AL_COUNT] || lease[AL_COUNT] > POLICY_OFFERS ||
        !lease[AL_PREPARED] || lease[AL_REQUEST] != state[CP_COST_REQUEST] ||
        lease[AL_STEPS] != h[H_STEPS] || lease[AL_ACTOR] != meta[PM_ACTOR] ||
        state[CP_ACTOR] != meta[PM_ACTOR] || policy_cast_actor(h) != meta[PM_ACTOR] ||
        state[CP_MENU_REQUEST] != meta[PM_REQUEST] || state[CP_MENU_STEPS] != h[H_STEPS] ||
        h[H_STEPS] != meta[PM_BOUNDARY_STEPS] || h[H_TURN] != meta[PM_TURN] ||
        h[H_TURN_STEP] != meta[PM_STEP]) {
        return false;
    }
    const int *request = requests + row * ANNOUNCEMENT_WORDS;
    return request[ANN_KIND] == ANN_KIND_CAST && request[ANN_SLOT] == slot &&
           request[ANN_INCARNATION] == state[CP_SOURCE_INCARNATION] &&
           request[ANN_ABILITY] == state[CP_ABILITY] &&
           bindings[row * AB_WORDS + AB_DEFINITION] == state[CP_DEFINITION] &&
           bindings[row * AB_WORDS + AB_ADMITTED] &&
           policy_announcement_binding(
               objects, nullptr, 0, request, bindings + row * AB_WORDS, meta[PM_ACTOR], slots);
}

__device__ void policy_spell_cost_next(const int *h, int *meta, int *state) {
    state[CP_MENU_REQUEST] = ++meta[PM_REQUEST];
    state[CP_MENU_STEPS] = h[H_STEPS];
    state[CP_DIRTY] = 1;
    meta[PM_OFFER_COUNT] = 0;
    ++meta[PM_DECISION_ID];
    ++meta[PM_SEMANTIC_DECISIONS];
}

__device__ bool policy_spell_cost_required(
    const int *requests, const int *bindings, const int *lease, int slot, int mode) {
    for (int row = 0; row < lease[AL_COUNT] && row < POLICY_OFFERS; ++row) {
        const int *request = requests + row * ANNOUNCEMENT_WORDS;
        if (request[ANN_KIND] == ANN_KIND_CAST && request[ANN_SLOT] == slot &&
            request[ANN_ABILITY] == mode && bindings[row * AB_WORDS + AB_ADMITTED] &&
            ((request[ANN_BASE_COST] &&
                 bindings[row * AB_WORDS + AB_PROFILE] != POLICY_RESOLUTION_CAST_PROFILE) ||
                request[ANN_FLASHBACK_OPTION] ||
                (bindings[row * AB_WORDS + AB_DEFINITION] == 106517 && !request[ANN_BASE_COST]) ||
                bindings[row * AB_WORDS + AB_DEFINITION] == 106569)) {
            return true;
        }
    }
    return false;
}

__device__ void policy_spell_cost_begin(const int *h, const int *objects, int *meta,
    const int *requests, const int *bindings, const int *lease, int *state, int selected,
    int slots) {
    const int *request = requests + selected * ANNOUNCEMENT_WORDS;
    int slot = request[ANN_SLOT];
    state[CP_SOURCE] = slot;
    state[CP_SOURCE_INCARNATION] = request[ANN_INCARNATION];
    state[CP_DEFINITION] = objects[slot * OBJECT_WORDS + F_DEFINITION];
    state[CP_KIND] = ANN_KIND_CAST;
    state[CP_ACTOR] = meta[PM_ACTOR];
    state[CP_ABILITY] = request[ANN_ABILITY];
    state[CP_PROFILE] = bindings[selected * AB_WORDS + AB_PROFILE];
    state[CP_SELECTED_REQUEST] = selected;
    state[CP_TARGETING] = 5;
    state[CP_COUNT] = state[CP_PAID] = 0;
    bool free_base = false;
    for (int row = 0; row < lease[AL_COUNT]; ++row) {
        const int *candidate = requests + row * ANNOUNCEMENT_WORDS;
        free_base |= candidate[ANN_KIND] == ANN_KIND_CAST && candidate[ANN_SLOT] == slot &&
                     candidate[ANN_ABILITY] == request[ANN_ABILITY] && candidate[ANN_BASE_COST] &&
                     bindings[row * AB_WORDS + AB_ADMITTED];
    }
    // Resolution producers fix the base permission. Their actual independent
    // costs remain model choices: paid two-brid, or replicate even when free.
    bool forced = state[CP_PROFILE] == POLICY_RESOLUTION_CAST_PROFILE;
    state[CP_COST_STAGE] = (request[ANN_FLASHBACK_OPTION] || (free_base && !forced))   ? 0
                           : state[CP_DEFINITION] == 106517 && !request[ANN_BASE_COST] ? 1
                                                                                       : 6;
    state[CP_COST_REQUEST] = lease[AL_REQUEST];
    meta[PM_MODE] = state[CP_COST_STAGE] == 1 ? PMODE_HYBRID_CHOOSE : PMODE_SPELL_COST;
    meta[PM_CURSOR] = slot;
    policy_spell_cost_next(h, meta, state);
}

// Prior model choices are the selected declaration/base and consumed color lanes.
// Future lanes and provisional target witnesses are deliberately independent.
__device__ bool policy_spell_cost_row(
    const int *request, const int *selected, const int *state, int stage) {
    if (request[ANN_KIND] != ANN_KIND_CAST || request[ANN_SLOT] != state[CP_SOURCE] ||
        request[ANN_INCARNATION] != state[CP_SOURCE_INCARNATION] ||
        request[ANN_ABILITY] != state[CP_ABILITY]) {
        return false;
    }
    if (!stage) {
        return true;
    }
    if (request[ANN_BASE_COST] != selected[ANN_BASE_COST] ||
        request[ANN_FLASHBACK_OPTION] != selected[ANN_FLASHBACK_OPTION]) {
        return false;
    }
    int mask = stage <= 1 ? 0 : (1 << (6 * (stage - 1))) - 1;
    return (request[ANN_TWO_BRID_COLORED] & mask) == (selected[ANN_TWO_BRID_COLORED] & mask);
}

extern "C" __global__ void policy_spell_cost_options_menu(const int *headers,
    const int *all_objects, const int *all_requests, const int *all_bindings, const int *all_lease,
    const int *all_native, const int *all_funded, const int *all_invoices, const int *all_bound,
    const int *variable_native, const int *variable_funded, const int *variable_admissions,
    const int *all_states, int *all_meta, int *all_offers, int games, int slots) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    int *meta = all_meta + game * PM_WORDS;
    if (meta[PM_ERROR] ||
        (meta[PM_MODE] != PMODE_SPELL_COST && meta[PM_MODE] != PMODE_HYBRID_CHOOSE)) {
        return;
    }
    const int *h = headers + game * HEADER_WORDS;
    if (h[H_COMMAND] != h[H_COMMAND_COUNT]) {
        return;
    }
    const int *objects = all_objects + (long long)game * slots * OBJECT_WORDS;
    const int *requests = all_requests + game * POLICY_OFFERS * ANNOUNCEMENT_WORDS;
    const int *bindings = all_bindings + game * POLICY_OFFERS * AB_WORDS;
    const int *lease = all_lease + game * AL_WORDS;
    const int *state = all_states + game * CP_WORDS;
    if (!policy_spell_cost_prefix(h, objects, meta, requests, bindings, lease, state, slots)) {
        policy_fault(meta, 9002);
        return;
    }
    const int *selected = requests + state[CP_SELECTED_REQUEST] * ANNOUNCEMENT_WORDS;
    int stage = state[CP_COST_STAGE], count = 0;
    int *offers = all_offers + game * POLICY_OFFERS * 3;
    bool seen[8] = {};
    for (int candidate = 0; candidate < (stage == 6 ? POLICY_OFFERS + 1 : lease[AL_COUNT]);
        ++candidate) {
        int row = game * (stage == 6 ? POLICY_OFFERS + 1 : POLICY_OFFERS) + candidate;
        const int *native = (stage == 6 ? variable_native : all_native) + row * 3;
        const int *funded = (stage == 6 ? variable_funded : all_funded) + row * 3;
        const int *request = requests + candidate * ANNOUNCEMENT_WORDS;
        if (stage != 6 && !policy_spell_cost_row(request, selected, state, stage)) {
            continue;
        }
        // A known native refusal has no retained funding witness. Its
        // neutral mode is not an unknown funding result for a legal route.
        if (!native[0] && (native[1] == ERR_COMMAND || native[1] == ERR_STALE)) {
            if (funded[0] || (stage != 6 && bindings[candidate * AB_WORDS + AB_ADMITTED])) {
                policy_fault(meta, 9002);
                return;
            }
            continue;
        }
        if ((!native[0] && ((native[1] && native[1] != ERR_COMMAND && native[1] != ERR_STALE) ||
                               (!native[1] && native[2] != h[H_MODE]))) ||
            (!funded[0] && ((funded[1] && funded[1] != ERR_COMMAND && funded[1] != ERR_STALE) ||
                               (!funded[1] && funded[2] != h[H_MODE]))) ||
            (stage == 6 && variable_admissions[row] < 0)) {
            policy_fault(meta, 9008);
            return;
        }
        if (stage != 6) {
            if (bindings[candidate * AB_WORDS + AB_ADMITTED] != funded[0]) {
                policy_fault(meta, 9002);
                return;
            }
            for (int word = 0; word < 9; ++word) {
                if (all_invoices[row * 9 + word] != all_bound[row * 9 + word]) {
                    policy_fault(meta, 9002);
                    return;
                }
            }
        }
        if (!funded[0]) {
            continue;
        }
        int operand = stage == 6 ? candidate
                      : !stage   ? request[ANN_BASE_COST] + 2 * request[ANN_FLASHBACK_OPTION]
                      : ((request[ANN_TWO_BRID_COLORED] >> (6 * (stage - 1))) & 63) ? stage
                                                                                    : 7;
        if (stage != 6 && seen[operand]) {
            continue;
        }
        if (stage == 6 && candidate == POLICY_OFFERS) {
            // Consign's positive generic increment bounds every greater count
            // only when this exact boundary is unfundable; never silently clip.
            policy_fault(meta, 9008);
            return;
        }
        if (count == POLICY_OFFERS) {
            policy_fault(meta, 9008);
            return;
        }
        int values[3] = {PF_SELECT, stage >= 1 && stage <= 5 ? operand : state[CP_SOURCE],
            stage >= 1 && stage <= 5 ? 0 : operand};
        for (int word = 0; word < 3; ++word) {
            if (meta[PM_OFFER_COUNT] &&
                (count >= meta[PM_OFFER_COUNT] || offers[count * 3 + word] != values[word])) {
                policy_fault(meta, 9002);
                return;
            }
            offers[count * 3 + word] = values[word];
        }
        if (stage != 6) {
            seen[operand] = true;
        }
        ++count;
    }
    if (!count || (meta[PM_OFFER_COUNT] && meta[PM_OFFER_COUNT] != count)) {
        policy_fault(meta, 9002);
        return;
    }
    meta[PM_OFFER_COUNT] = count;
    meta[PM_COUNT] = stage;
}

__device__ void policy_spell_cost_continue(int *h, const int *objects, int *meta, int *requests,
    const bool *targeted, const int *bindings, const int *lease, int *state, int *records,
    int *announcements, int *command, int slots) {
    int selected = state[CP_SELECTED_REQUEST];
    int *request = requests + selected * ANNOUNCEMENT_WORDS;
    if (policy_spell_cost_request(state[CP_DEFINITION], request)) {
        policy_spell_cost_begin_selected(
            h, objects, meta, requests, bindings, lease, state, records, selected, slots);
        return;
    }
    if (!request[ANN_BASE_COST] && policy_spell_x_definition(state[CP_DEFINITION])) {
        state[CP_TARGETING] = 4;
        meta[PM_MODE] = PMODE_CAST_X;
    } else if (targeted[selected]) {
        state[CP_TARGETING] = 1;
        meta[PM_MODE] = PMODE_CAST_TARGET;
    } else {
        for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
            announcements[word] = request[word];
        }
        state[CP_TARGETING] = 0;
        policy_bind_announcement(h, meta, request, bindings + selected * AB_WORDS, state);
        policy_cast_command(h, meta, command, CMD_BEGIN_ANNOUNCEMENT, meta[PM_ACTOR]);
    }
    policy_spell_cost_next(h, meta, state);
}

__device__ bool policy_spell_cost_options_select(int *h, const int *objects, int *meta,
    const int *handle, int *requests, const bool *targeted, const int *bindings, const int *lease,
    const int *funded, int *state, int *records, int *announcements, int *command, int slots) {
    if (meta[PM_MODE] != PMODE_SPELL_COST && meta[PM_MODE] != PMODE_HYBRID_CHOOSE) {
        if (!policy_cast_root_mode(meta[PM_MODE]) || handle[2] != PF_CAST || handle[4]) {
            return false;
        }
        if (!policy_spell_cost_required(requests, bindings, lease, handle[3], 0)) {
            return false;
        }
        int selected = -1;
        for (int row = 0; row < lease[AL_COUNT] && row < POLICY_OFFERS; ++row) {
            const int *request = requests + row * ANNOUNCEMENT_WORDS;
            if (request[ANN_KIND] == ANN_KIND_CAST && request[ANN_SLOT] == handle[3] &&
                bindings[row * AB_WORDS + AB_ADMITTED]) {
                selected = row;
                break;
            }
        }
        if (selected < 0 || !lease[AL_PREPARED] || lease[AL_REQUEST] != meta[PM_REQUEST] ||
            lease[AL_STEPS] != h[H_STEPS] || lease[AL_ACTOR] != meta[PM_ACTOR] ||
            !policy_announcement_binding(objects, nullptr, 0,
                requests + selected * ANNOUNCEMENT_WORDS, bindings + selected * AB_WORDS,
                meta[PM_ACTOR], slots)) {
            policy_fault(meta, 9002);
            return true;
        }
        policy_spell_cost_begin(
            h, objects, meta, requests, bindings, lease, state, selected, slots);
        return true;
    }
    if (!policy_spell_cost_prefix(h, objects, meta, requests, bindings, lease, state, slots) ||
        handle[2] != PF_SELECT) {
        policy_fault(meta, 9002);
        return true;
    }
    int stage = state[CP_COST_STAGE], selected = state[CP_SELECTED_REQUEST];
    const int *prior = requests + selected * ANNOUNCEMENT_WORDS;
    if (stage == 6) {
        int count = handle[4];
        if (handle[3] != state[CP_SOURCE] || count < 0 || count >= POLICY_OFFERS ||
            !funded[count * 3]) {
            policy_fault(meta, 9002);
            return true;
        }
        requests[selected * ANNOUNCEMENT_WORDS + ANN_REPLICATE_COUNT] = count;
    } else {
        int chosen = -1;
        for (int row = 0; row < lease[AL_COUNT]; ++row) {
            const int *request = requests + row * ANNOUNCEMENT_WORDS;
            int operand = !stage ? request[ANN_BASE_COST] + 2 * request[ANN_FLASHBACK_OPTION]
                          : ((request[ANN_TWO_BRID_COLORED] >> (6 * (stage - 1))) & 63) ? stage
                                                                                        : 7;
            if (bindings[row * AB_WORDS + AB_ADMITTED] &&
                policy_spell_cost_row(request, prior, state, stage) &&
                (!stage ? handle[3] == state[CP_SOURCE] && handle[4] == operand
                        : handle[3] == operand && !handle[4])) {
                chosen = row;
                break;
            }
        }
        if (chosen < 0) {
            policy_fault(meta, 9002);
            return true;
        }
        state[CP_SELECTED_REQUEST] = selected = chosen;
    }
    ++meta[PM_COMPONENTS];
    const int *request = requests + selected * ANNOUNCEMENT_WORDS;
    if (!stage && !request[ANN_BASE_COST] && state[CP_DEFINITION] == 106517) {
        state[CP_COST_STAGE] = 1;
        meta[PM_MODE] = PMODE_HYBRID_CHOOSE;
    } else if (stage >= 1 && stage < 5) {
        ++state[CP_COST_STAGE];
    } else if (stage != 6 && state[CP_DEFINITION] == 106569) {
        state[CP_COST_STAGE] = 6;
        meta[PM_MODE] = PMODE_SPELL_COST;
    } else {
        policy_spell_cost_continue(h, objects, meta, requests, targeted, bindings, lease, state,
            records, announcements, command, slots);
        return true;
    }
    policy_spell_cost_next(h, meta, state);
    return true;
}

extern "C" __global__ void policy_spell_cost_variable_requests(const int *headers,
    const int *root_requests, const int *states, const int *all_meta, int *requests, int *players,
    int *requested, int games) {
    int row = blockIdx.x * blockDim.x + threadIdx.x;
    if (row >= games * (POLICY_OFFERS + 1)) {
        return;
    }
    int game = row / (POLICY_OFFERS + 1), count = row % (POLICY_OFFERS + 1);
    const int *state = states + game * CP_WORDS;
    const int *meta = all_meta + game * PM_WORDS;
    int selected = state[CP_SELECTED_REQUEST];
    bool active = !meta[PM_ERROR] && meta[PM_MODE] == PMODE_SPELL_COST &&
                  state[CP_TARGETING] == 5 && state[CP_COST_STAGE] == 6 && selected >= 0 &&
                  selected < POLICY_OFFERS && policy_cast_window(headers + game * HEADER_WORDS);
    if (!count) {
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
    requests[row * ANNOUNCEMENT_WORDS + ANN_REPLICATE_COUNT] = count;
    requests[row * ANNOUNCEMENT_WORDS + ANN_TARGET] = 0;
    requests[row * ANNOUNCEMENT_WORDS + ANN_TARGET_INCARNATION] = 0;
    players[row] = state[CP_ACTOR];
}
