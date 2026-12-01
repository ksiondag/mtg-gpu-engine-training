// A source CAST precedes its model-owned declaration choice. No world mutation
// occurs before MODE commits an exact native declaration into the usual BEGIN.
__device__ bool policy_spell_mode_prefix(const int *h, const int *objects, const int *meta,
    const int *state, const int *lease, int slots) {
    int slot = state[CP_SOURCE];
    return policy_cast_window(h) && h[H_COMMAND] == h[H_COMMAND_COUNT] &&
           meta[PM_MODE] == PMODE_CAST_MODE && meta[PM_STATUS] == 1 && state[CP_TARGETING] == 3 &&
           state[CP_KIND] == ANN_KIND_CAST && state[CP_SELECTED_REQUEST] == -1 &&
           !state[CP_ABILITY] && slot > 0 && slot < slots &&
           (policy_resolution_cast_kind(h)
                   ? state[CP_PROFILE] == POLICY_RESOLUTION_CAST_PROFILE
                   : state[CP_PROFILE] ==
                         policy_cast_origin_profile(objects + slot * OBJECT_WORDS)) &&
           state[CP_ACTOR] == meta[PM_ACTOR] && policy_cast_actor(h) == meta[PM_ACTOR] &&
           h[H_TURN] == meta[PM_TURN] && h[H_TURN_STEP] == meta[PM_STEP] &&
           h[H_STEPS] == meta[PM_BOUNDARY_STEPS] && state[CP_MENU_REQUEST] == meta[PM_REQUEST] &&
           state[CP_MENU_STEPS] == h[H_STEPS] && lease[AL_PREPARED] &&
           lease[AL_REQUEST] == meta[PM_REQUEST] - 1 && lease[AL_STEPS] == h[H_STEPS] &&
           lease[AL_ACTOR] == meta[PM_ACTOR] &&
           objects[slot * OBJECT_WORDS + F_DEFINITION] == state[CP_DEFINITION] &&
           objects[slot * OBJECT_WORDS + F_INCARNATION] == state[CP_SOURCE_INCARNATION] &&
           (objects[slot * OBJECT_WORDS + F_ZONE] == Z_EXILE ||
               objects[slot * OBJECT_WORDS + F_OWNER] == meta[PM_ACTOR]);
}

extern "C" __global__ void policy_spell_mode_menu(const int *headers, const int *all_objects,
    const int *modes, int mode_count, const int *all_requests, const int *all_bindings,
    const int *all_lease, const int *all_invoices, const int *all_bound_invoices,
    const int *all_native, const int *all_witnesses, const int *all_states, int *all_meta,
    int *all_offers, int games, int slots) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    int *meta = all_meta + game * PM_WORDS;
    if (meta[PM_ERROR] || meta[PM_MODE] != PMODE_CAST_MODE) {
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
    const int *lease = all_lease + game * AL_WORDS;
    if (!policy_spell_mode_prefix(h, objects, meta, state, lease, slots) || lease[AL_COUNT] < 0 ||
        lease[AL_COUNT] > POLICY_OFFERS) {
        policy_fault(meta, 9002);
        return;
    }
    int count = 0;
    int *offers = all_offers + game * POLICY_OFFERS * 3;
    for (int row = 0; row < lease[AL_COUNT]; ++row) {
        int offset = game * POLICY_OFFERS + row;
        const int *request = all_requests + offset * ANNOUNCEMENT_WORDS;
        if (request[ANN_KIND] != ANN_KIND_CAST || request[ANN_SLOT] != state[CP_SOURCE]) {
            continue;
        }
        const int *binding = all_bindings + offset * AB_WORDS;
        int index =
            spell_declaration_index(modes, mode_count, state[CP_DEFINITION], request[ANN_ABILITY]);
        if (request[ANN_INCARNATION] != state[CP_SOURCE_INCARNATION] ||
            binding[AB_DEFINITION] != state[CP_DEFINITION] ||
            binding[AB_PROFILE] != state[CP_PROFILE] || index < 0 ||
            !policy_spell_declaration_supported(modes + index * SPELL_MODE_WORDS)) {
            policy_fault(meta, 9002);
            return;
        }
        const int *native = all_native + offset * 3;
        if (!native[0] && ((native[1] && native[1] != ERR_COMMAND && native[1] != ERR_STALE) ||
                              (!native[1] && native[2] != h[H_MODE]))) {
            policy_fault(meta, 9008);
            return;
        }
        if (binding[AB_ADMITTED] != all_witnesses[offset * 3]) {
            policy_fault(meta, 9002);
            return;
        }
        for (int word = 0; word < MANA_TYPE_COUNT + 3; ++word) {
            if (all_invoices[offset * (MANA_TYPE_COUNT + 3) + word] !=
                all_bound_invoices[offset * (MANA_TYPE_COUNT + 3) + word]) {
                policy_fault(meta, 9002);
                return;
            }
        }
        if (!binding[AB_ADMITTED]) {
            continue;
        }
        bool duplicate = false;
        for (int prior = 0; prior < row; ++prior) {
            const int *earlier = all_requests + (game * POLICY_OFFERS + prior) * ANNOUNCEMENT_WORDS;
            duplicate |= earlier[ANN_KIND] == ANN_KIND_CAST &&
                         earlier[ANN_SLOT] == request[ANN_SLOT] &&
                         earlier[ANN_ABILITY] == request[ANN_ABILITY] &&
                         all_bindings[(game * POLICY_OFFERS + prior) * AB_WORDS + AB_ADMITTED];
        }
        if (duplicate) {
            continue;
        }
        if (count == POLICY_OFFERS) {
            policy_fault(meta, 9008);
            return;
        }
        int position = count;
        if (state[CP_DEFINITION] == 106570) {
            int mask = modes[index * SPELL_MODE_WORDS + SPELL_MODE_SELECTED_MODES];
            // Retained Sublime MODE enumerates masks1..31. With q6=0 their
            // tie order is significant, independent of native table row order.
            while (position > 0) {
                int prior_selection = offers[(position - 1) * 3 + 1];
                int prior_ordinal = offers[(position - 1) * 3 + 2];
                int prior_mask = prior_selection < 0 ? -prior_selection : 1 << (prior_ordinal - 1);
                if (prior_mask < mask) {
                    break;
                }
                for (int word = 0; word < 3; ++word) {
                    offers[position * 3 + word] = offers[(position - 1) * 3 + word];
                }
                --position;
            }
        }
        offers[position * 3] = PF_MODE;
        offers[position * 3 + 1] = request[ANN_ABILITY];
        // Singleton declarations retain printed child order. Composite ordinal
        // order is this projection's combination encoding.
        offers[position * 3 + 2] = spell_declaration_ordinal(modes, index);
        ++count;
    }
    if (!count || (meta[PM_OFFER_COUNT] && meta[PM_OFFER_COUNT] != count)) {
        policy_fault(meta, 9002);
        return;
    }
    meta[PM_OFFER_COUNT] = count;
}

__device__ bool policy_spell_mode_select(int *h, const int *objects, int *meta, const int *handle,
    const int *modes, int mode_count, int *requests, const int *bindings, const int *lease,
    int *state, int *records, int *announcements, int *command, int slots) {
    if (meta[PM_MODE] != PMODE_CAST_MODE) {
        if (!policy_cast_root_mode(meta[PM_MODE]) || handle[2] != PF_CAST || handle[3] <= 0 ||
            handle[3] >= slots || handle[4]) {
            return false;
        }
        int source = handle[3], definition = objects[source * OBJECT_WORDS + F_DEFINITION];
        bool modal = false, admitted = false;
        for (int index = 0; index < mode_count; ++index) {
            modal |= spell_declaration_matches(modes + index * SPELL_MODE_WORDS, definition);
        }
        if (!modal) {
            return false;
        }
        if (lease[AL_COUNT] < 0 || lease[AL_COUNT] > POLICY_OFFERS) {
            policy_fault(meta, 9008);
            return true;
        }
        for (int row = 0; row < lease[AL_COUNT]; ++row) {
            const int *proposal = requests + row * ANNOUNCEMENT_WORDS;
            const int *binding = bindings + row * AB_WORDS;
            if (proposal[ANN_KIND] == ANN_KIND_CAST && proposal[ANN_SLOT] == source &&
                binding[AB_ADMITTED] &&
                policy_announcement_binding(
                    objects, nullptr, 0, proposal, binding, meta[PM_ACTOR], slots)) {
                admitted = true;
            }
        }
        if (!admitted || !lease[AL_PREPARED] || lease[AL_REQUEST] != meta[PM_REQUEST] ||
            lease[AL_STEPS] != h[H_STEPS] || lease[AL_ACTOR] != meta[PM_ACTOR]) {
            policy_fault(meta, 9002);
            return true;
        }
        state[CP_SOURCE] = source;
        state[CP_SOURCE_INCARNATION] = objects[source * OBJECT_WORDS + F_INCARNATION];
        state[CP_DEFINITION] = definition;
        state[CP_ACTOR] = meta[PM_ACTOR];
        state[CP_KIND] = ANN_KIND_CAST;
        state[CP_ABILITY] = 0;
        state[CP_PROFILE] = policy_resolution_cast_kind(h)
                                ? POLICY_RESOLUTION_CAST_PROFILE
                                : policy_cast_origin_profile(objects + source * OBJECT_WORDS);
        state[CP_SELECTED_REQUEST] = -1;
        state[CP_TARGETING] = 3;
        state[CP_DIRTY] = 1;
        meta[PM_MODE] = PMODE_CAST_MODE;
        meta[PM_CURSOR] = source;
        meta[PM_OFFER_COUNT] = 0;
        ++meta[PM_REQUEST];
        state[CP_MENU_REQUEST] = meta[PM_REQUEST];
        state[CP_MENU_STEPS] = h[H_STEPS];
        ++meta[PM_DECISION_ID];
        ++meta[PM_SEMANTIC_DECISIONS];
        return true;
    }
    if (!policy_spell_mode_prefix(h, objects, meta, state, lease, slots) || handle[2] != PF_MODE ||
        lease[AL_COUNT] < 0 || lease[AL_COUNT] > POLICY_OFFERS) {
        policy_fault(meta, 9002);
        return true;
    }
    int index = spell_declaration_index(modes, mode_count, state[CP_DEFINITION], handle[3]);
    if (index < 0 || !policy_spell_declaration_supported(modes + index * SPELL_MODE_WORDS) ||
        handle[4] != spell_declaration_ordinal(modes, index)) {
        policy_fault(meta, 9002);
        return true;
    }
    int selected = -1;
    for (int row = 0; row < lease[AL_COUNT]; ++row) {
        const int *request = requests + row * ANNOUNCEMENT_WORDS;
        if (request[ANN_KIND] == ANN_KIND_CAST && request[ANN_SLOT] == state[CP_SOURCE] &&
            request[ANN_ABILITY] == handle[3]) {
            if (bindings[row * AB_WORDS + AB_ADMITTED] && selected < 0) {
                selected = row;
            }
        }
    }
    if (selected < 0 || !bindings[selected * AB_WORDS + AB_ADMITTED] ||
        !policy_announcement_binding(objects, nullptr, 0, requests + selected * ANNOUNCEMENT_WORDS,
            bindings + selected * AB_WORDS, meta[PM_ACTOR], slots)) {
        policy_fault(meta, 9002);
        return true;
    }
    int mask = modes[index * SPELL_MODE_WORDS + SPELL_MODE_SELECTED_MODES];
    // Retained Sublime singletons expose the chosen printed bit and its 1-based
    // printed position. This records the actual decision, never a future target.
    records[PCT_SELECTED_MODES] = state[CP_DEFINITION] == 106570 ? mask : 0;
    records[PCT_CURSOR] = state[CP_DEFINITION] == 106570 ? __ffs(mask) : 0;
    if (policy_spell_cost_required(requests, bindings, lease, state[CP_SOURCE], handle[3])) {
        ++meta[PM_COMPONENTS];
        policy_spell_cost_begin(
            h, objects, meta, requests, bindings, lease, state, selected, slots);
        return true;
    }
    const int *proposal = requests + selected * ANNOUNCEMENT_WORDS;
    // The funded admission target is only an existence witness. Keep the exact
    // selected declaration and let the model choose its own native-legal target.
    if (modes[index * SPELL_MODE_WORDS + SPELL_MODE_TARGET_FILTER]) {
        state[CP_SELECTED_REQUEST] = selected;
        state[CP_ABILITY] = proposal[ANN_ABILITY];
        state[CP_TARGETING] = 1;
        state[CP_TARGET_ROLE] = state[CP_TARGET_FROZEN_ROLES] = 0;
        meta[PM_MODE] = PMODE_CAST_TARGET;
        meta[PM_OFFER_COUNT] = 0;
        state[CP_MENU_REQUEST] = ++meta[PM_REQUEST];
        ++meta[PM_DECISION_ID];
        ++meta[PM_SEMANTIC_DECISIONS];
        ++meta[PM_COMPONENTS];
        return true;
    }
    for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
        announcements[word] = proposal[word];
    }
    state[CP_SELECTED_REQUEST] = selected;
    state[CP_TARGETING] = 0;
    policy_bind_announcement(h, meta, proposal, bindings + selected * AB_WORDS, state);
    policy_cast_command(h, meta, command, CMD_BEGIN_ANNOUNCEMENT, meta[PM_ACTOR]);
    ++meta[PM_REQUEST];
    ++meta[PM_SEMANTIC_DECISIONS];
    return true;
}
