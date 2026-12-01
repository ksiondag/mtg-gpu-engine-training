// Model modes 58/59/60: policy construction over shared native cost/funding services.
__device__ bool policy_spell_cost_definition(int definition) {
    return definition == 106295 || definition == 106250;
}
// Constructor shape only; native origin/permission/discard rules certify it.
__device__ bool policy_spell_discard_request(int definition, const int *request) {
    return definition == 106399 && request[ANN_KIND] == ANN_KIND_CAST &&
           request[ANN_FLASHBACK_OPTION] == FLASHBACK_OPTION_INTRINSIC;
}
__device__ bool policy_spell_cost_request(int definition, const int *request) {
    return policy_spell_cost_definition(definition) ||
           policy_spell_discard_request(definition, request);
}
__device__ bool policy_spell_cost_mode(int mode) {
    return mode == PMODE_ADDITIONAL_COST || mode == PMODE_OR_COST_CHOOSE ||
           mode == PMODE_OR_COST_SACRIFICE || mode == PMODE_FLASHBACK_DISCARD;
}

extern "C" __global__ void policy_spell_cost_schedule(const int *headers, const int *meta,
    const int *states, const int *roots, int *requested, int *selected, int *single, int *players,
    int games) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    const int *h = headers + game * HEADER_WORDS;
    const int *m = meta + game * PM_WORDS;
    const int *s = states + game * CP_WORDS;
    bool ready = policy_cast_window(h) && h[H_COMMAND] == h[H_COMMAND_COUNT] && !m[PM_ERROR];
    requested[game] =
        ready && (policy_cast_root_mode(m[PM_MODE]) || m[PM_MODE] == PMODE_SPELL_COST ||
                     m[PM_MODE] == PMODE_HYBRID_CHOOSE);
    int row = s[CP_SELECTED_REQUEST];
    bool choice = ready && policy_spell_cost_mode(m[PM_MODE]) && row >= 0 && row < POLICY_OFFERS;
    selected[game * 2] = choice ? 0 : -1;
    selected[game * 2 + 1] = 0;
    players[game] = m[PM_ACTOR];
    int *request = single + game * ANNOUNCEMENT_WORDS;
    for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
        request[word] =
            choice ? roots[(game * POLICY_OFFERS + row) * ANNOUNCEMENT_WORDS + word] : 0;
    }
    // Actual branch/participant inputs remain in roots. Only the derivative
    // domain proposer resets them to enumerate independently priced alternatives.
    request[ANN_COST_CHOICE] = request[ANN_SACRIFICE_SLOT] = request[ANN_SACRIFICE_INCARNATION] = 0;
    request[ANN_BEHOLD_SLOT] = request[ANN_BEHOLD_INCARNATION] = request[ANN_BEHOLD_DEFINITION] = 0;
    request[ANN_DISCARD_SLOT] = request[ANN_DISCARD_INCARNATION] = 0;
}

extern "C" __global__ void policy_spell_cost_mask(
    const int *meta, const int *states, int *roots, const int *bindings, int *masked, int games) {
    int row = blockIdx.x * blockDim.x + threadIdx.x;
    if (row >= games * POLICY_OFFERS) {
        return;
    }
    int mode = meta[(row / POLICY_OFFERS) * PM_WORDS + PM_MODE];
    int *request = roots + row * ANNOUNCEMENT_WORDS;
    const int *state = states + (row / POLICY_OFFERS) * CP_WORDS;
    bool actual_target = mode == PMODE_CAST_TARGET && state[CP_TARGETING] == 1 &&
                         state[CP_SELECTED_REQUEST] == row % POLICY_OFFERS;
    masked[row] =
        !actual_target && request[ANN_KIND] == ANN_KIND_CAST &&
                policy_spell_cost_request(bindings[row * AB_WORDS + AB_DEFINITION], request)
            ? request[ANN_KIND]
            : 0;
    if (masked[row]) {
        request[ANN_KIND] = 0;
    }
}

extern "C" __global__ void policy_spell_cost_restore(const int *headers, const int *masked,
    const int *expanded, const int *emission, const int *admissions, const int *funded,
    const int *prices, int *roots, int *native, int *invoices, int *root_funded, int *meta,
    int games) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    int *m = meta + game * PM_WORDS;
    int mode = headers[game * HEADER_WORDS + H_MODE];
    const int *summary = emission + (game * (POLICY_OFFERS + 1) + POLICY_OFFERS) * 3;
    for (int root = 0; root < POLICY_OFFERS; ++root) {
        int row = game * POLICY_OFFERS + root;
        if (!masked[row]) {
            continue;
        }
        int *request = roots + row * ANNOUNCEMENT_WORDS;
        request[ANN_KIND] = masked[row];
        if ((!policy_cast_root_mode(m[PM_MODE]) && m[PM_MODE] != PMODE_SPELL_COST &&
                m[PM_MODE] != PMODE_HYBRID_CHOOSE) ||
            m[PM_ERROR]) {
            continue;
        }
        if (summary[1] || summary[0] < 0 || summary[0] > POLICY_OFFERS) {
            policy_fault(m, 9008);
            continue;
        }
        int witness = -1, eligible = -1;
        bool uncertain = false;
        for (int item = 0; item < summary[0]; ++item) {
            int at = game * POLICY_OFFERS + item;
            const int *candidate = expanded + at * ANNOUNCEMENT_WORDS;
            if (candidate[ANN_SLOT] != request[ANN_SLOT] ||
                candidate[ANN_INCARNATION] != request[ANN_INCARNATION] ||
                candidate[ANN_ABILITY] != request[ANN_ABILITY] ||
                candidate[ANN_BASE_COST] != request[ANN_BASE_COST] ||
                candidate[ANN_TWO_BRID_COLORED] != request[ANN_TWO_BRID_COLORED] ||
                candidate[ANN_CHOSEN_X] != request[ANN_CHOSEN_X] ||
                candidate[ANN_REPLICATE_COUNT] != request[ANN_REPLICATE_COUNT] ||
                candidate[ANN_FLASHBACK_OPTION] != request[ANN_FLASHBACK_OPTION]) {
                continue;
            }
            if (eligible < 0) {
                eligible = at;
            }
            uncertain |= admissions[at] < 0;
            if (admissions[at] == 1 && witness < 0) {
                witness = at;
            }
        }
        if (uncertain) {
            policy_fault(m, 9008);
            continue;
        }
        int chosen = witness >= 0 ? witness : eligible;
        for (int word = 0; word < 3; ++word) {
            native[row * 3 + word] = word == 0 ? chosen >= 0 : word == 1 ? 0 : mode;
            root_funded[row * 3 + word] = witness >= 0 ? funded[witness * 3 + word]
                                          : word == 2  ? mode
                                                       : 0;
        }
        for (int word = 0; word < 9; ++word) {
            invoices[row * 9 + word] = chosen >= 0 ? prices[chosen * 9 + word] : word ? 0 : -1;
        }
    }
}

extern "C" __global__ void policy_spell_cost_menu(const int *headers, const int *objects,
    const int *roots, const int *bindings, const int *lease, const int *states, const int *native,
    const int *admissions, const int *prices, int *domain, int *bound_prices, int *meta,
    int *offers, int games, int slots) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    const int *h = headers + game * HEADER_WORDS;
    int *m = meta + game * PM_WORDS;
    const int *s = states + game * CP_WORDS;
    if (!policy_spell_cost_mode(m[PM_MODE]) || m[PM_ERROR] || h[H_COMMAND] != h[H_COMMAND_COUNT]) {
        return;
    }
    int selected = s[CP_SELECTED_REQUEST], source = s[CP_SOURCE];
    if (!policy_cast_window(h) || s[CP_TARGETING] != 3 || selected < 0 ||
        selected >= lease[game * AL_WORDS + AL_COUNT] || selected >= POLICY_OFFERS || source <= 0 ||
        source >= slots || s[CP_MENU_REQUEST] != m[PM_REQUEST] || s[CP_MENU_STEPS] != h[H_STEPS] ||
        policy_cast_actor(h) != s[CP_ACTOR] || m[PM_ACTOR] != s[CP_ACTOR] ||
        objects[((long long)game * slots + source) * OBJECT_WORDS + F_INCARNATION] !=
            s[CP_SOURCE_INCARNATION] ||
        objects[((long long)game * slots + source) * OBJECT_WORDS + F_DEFINITION] !=
            s[CP_DEFINITION] ||
        roots[(game * POLICY_OFFERS + selected) * ANNOUNCEMENT_WORDS + ANN_SLOT] != source ||
        !bindings[(game * POLICY_OFFERS + selected) * AB_WORDS + AB_ADMITTED]) {
        policy_fault(m, 9002);
        return;
    }
    bool frozen = m[PM_OFFER_COUNT] != 0;
    int count = 0;
    bool sacrifice = false;
    for (int participant = 0; participant < slots; ++participant) {
        int row = game * slots + participant;
        const int *result = native + row * 3;
        if (admissions[row] < 0 ||
            (!result[0] && ((result[1] && result[1] != ERR_COMMAND && result[1] != ERR_STALE) ||
                               (!result[1] && result[2] != h[H_MODE])))) {
            policy_fault(m, 9008);
            return;
        }
        int values[PD_COST_WORDS] = {admissions[row] == 1,
            admissions[row] == 1 && participant
                ? objects[((long long)game * slots + participant) * OBJECT_WORDS + F_INCARNATION]
                : 0,
            admissions[row] == 1 && participant
                ? objects[((long long)game * slots + participant) * OBJECT_WORDS + F_DEFINITION]
                : 0};
        int *entry = domain + row * PD_COST_WORDS;
        for (int word = 0; word < PD_COST_WORDS; ++word) {
            if (frozen && entry[word] != values[word]) {
                policy_fault(m, 9002);
                return;
            }
            entry[word] = values[word];
        }
        for (int word = 0; word < 9; ++word) {
            int at = (game * (slots + PLAYER_COUNT) + participant) * 9 + word;
            if (frozen && values[0] && bound_prices[at] != prices[row * 9 + word]) {
                policy_fault(m, 9002);
                return;
            }
            bound_prices[at] = prices[row * 9 + word];
        }
        if (!values[0]) {
            continue;
        }
        sacrifice |= participant != 0;
        if (count >= POLICY_OFFERS) {
            policy_fault(m, 9008);
            return;
        }
        int *offer = offers + (game * POLICY_OFFERS + count) * 3;
        if (m[PM_MODE] == PMODE_FLASHBACK_DISCARD) {
            if (!participant) {
                continue;
            }
            offer[0] = PF_DISCARD;
            offer[1] = participant;
            offer[2] = values[1];
        } else if (m[PM_MODE] == PMODE_OR_COST_CHOOSE) {
            if (participant) {
                continue;
            }
            offer[0] = PF_CONFIRM;
            offer[1] = source;
            offer[2] = SPELL_COST_CHOICE_PAY_GENERIC;
        } else if (m[PM_MODE] == PMODE_OR_COST_SACRIFICE) {
            if (!participant) {
                continue;
            }
            offer[0] = PF_SELECT;
            offer[1] = participant;
            offer[2] = values[1] + 1;
        } else {
            offer[0] = participant ? PF_BEHOLD : PF_PAY_EXTRA;
            offer[1] = participant ? participant : source;
            offer[2] = participant ? values[1] + 1 : s[CP_SOURCE_INCARNATION] + 1;
        }
        ++count;
    }
    if (m[PM_MODE] == PMODE_OR_COST_CHOOSE && sacrifice) {
        if (count >= POLICY_OFFERS) {
            policy_fault(m, 9008);
            return;
        }
        int *offer = offers + (game * POLICY_OFFERS + count++) * 3;
        offer[0] = PF_CONFIRM;
        offer[1] = source;
        offer[2] = SPELL_COST_CHOICE_SACRIFICE;
    }
    if (!count || (frozen && count != m[PM_OFFER_COUNT])) {
        policy_fault(m, count ? 9002 : 9008);
        return;
    }
    m[PM_OFFER_COUNT] = count;
    m[PM_STATUS] = 1;
}

// Enter the retained additional-cost constructor for an exact already-chosen
// base. Ordinary source entry and S6 composition share this one implementation.
__device__ void policy_spell_cost_begin_selected(int *h, const int *objects, int *m, int *roots,
    const int *bindings, const int *lease, int *s, int *records, int selected, int slots) {
    bool opening = policy_cast_root_mode(m[PM_MODE]);
    if (!policy_cast_window(h) || h[H_COMMAND] != h[H_COMMAND_COUNT] || selected < 0 ||
        selected >= lease[AL_COUNT] || lease[AL_COUNT] > POLICY_OFFERS ||
        !bindings[selected * AB_WORDS + AB_ADMITTED] || !lease[AL_PREPARED] ||
        lease[AL_REQUEST] != (opening ? m[PM_REQUEST] : s[CP_COST_REQUEST]) ||
        lease[AL_STEPS] != h[H_STEPS] || lease[AL_ACTOR] != m[PM_ACTOR] ||
        (!opening && (s[CP_TARGETING] != 5 || s[CP_SELECTED_REQUEST] != selected ||
                         m[PM_MODE] != PMODE_SPELL_COST)) ||
        !policy_spell_cost_request(
            bindings[selected * AB_WORDS + AB_DEFINITION], roots + selected * ANNOUNCEMENT_WORDS)) {
        policy_fault(m, 9002);
        return;
    }
    int *request = roots + selected * ANNOUNCEMENT_WORDS;
    int source = request[ANN_SLOT];
    if (!policy_announcement_binding(
            objects, nullptr, 0, request, bindings + selected * AB_WORDS, m[PM_ACTOR], slots)) {
        policy_fault(m, 9002);
        return;
    }
    s[CP_COUNT] = s[CP_PAID] = 0; // Shared CAST-role aliases, before payment.
    records[PCT_SELECTED_MODES] = records[PCT_CURSOR] = 0;
    s[CP_SELECTED_REQUEST] = selected;
    s[CP_SOURCE] = source;
    s[CP_SOURCE_INCARNATION] = request[ANN_INCARNATION];
    s[CP_DEFINITION] = bindings[selected * AB_WORDS + AB_DEFINITION];
    s[CP_KIND] = ANN_KIND_CAST;
    s[CP_PROFILE] = bindings[selected * AB_WORDS + AB_PROFILE];
    s[CP_ABILITY] = request[ANN_ABILITY];
    s[CP_ACTOR] = m[PM_ACTOR];
    s[CP_TARGETING] = 3;
    m[PM_MODE] = policy_spell_discard_request(s[CP_DEFINITION], request) ? PMODE_FLASHBACK_DISCARD
                 : s[CP_DEFINITION] == 106295                            ? PMODE_OR_COST_CHOOSE
                                                                         : PMODE_ADDITIONAL_COST;
    m[PM_CURSOR] = source;
    m[PM_STATUS] = 1;
    m[PM_OFFER_COUNT] = 0;
    ++m[PM_REQUEST];
    ++m[PM_DECISION_ID];
    ++m[PM_SEMANTIC_DECISIONS];
    s[CP_MENU_REQUEST] = m[PM_REQUEST];
    s[CP_MENU_STEPS] = h[H_STEPS];
    return;
}

__device__ bool policy_spell_cost_select(int *h, const int *objects, int *m, const int *handle,
    int *roots, const int *bindings, const int *lease, const int *domain, int *s, int *records,
    int *announcements, int *command, int slots) {
    bool opening = policy_cast_root_mode(m[PM_MODE]) && handle[2] == PF_CAST;
    if (lease[AL_COUNT] < 0 || lease[AL_COUNT] > POLICY_OFFERS) {
        policy_fault(m, 9002);
        return true;
    }
    int selected = s[CP_SELECTED_REQUEST];
    if (opening) {
        selected = -1;
        for (int row = 0; row < lease[AL_COUNT]; ++row) {
            if (roots[row * ANNOUNCEMENT_WORDS + ANN_KIND] == ANN_KIND_CAST &&
                roots[row * ANNOUNCEMENT_WORDS + ANN_SLOT] == handle[3] &&
                policy_spell_cost_definition(bindings[row * AB_WORDS + AB_DEFINITION]) &&
                bindings[row * AB_WORDS + AB_ADMITTED]) {
                selected = row;
                break;
            }
        }
        if (selected < 0) {
            return false;
        }
    } else if (!policy_spell_cost_mode(m[PM_MODE])) {
        return false;
    }
    if (!policy_cast_window(h) || selected < 0 || selected >= lease[AL_COUNT] ||
        selected >= POLICY_OFFERS || !bindings[selected * AB_WORDS + AB_ADMITTED]) {
        policy_fault(m, 9002);
        return true;
    }
    int *request = roots + selected * ANNOUNCEMENT_WORDS;
    int source = request[ANN_SLOT];
    if (source <= 0 || source >= slots ||
        objects[source * OBJECT_WORDS + F_INCARNATION] != request[ANN_INCARNATION] ||
        objects[source * OBJECT_WORDS + F_DEFINITION] !=
            bindings[selected * AB_WORDS + AB_DEFINITION] ||
        (policy_resolution_cast_kind(h) &&
            !policy_resolution_cast_source(h, objects + source * OBJECT_WORDS, source)) ||
        !policy_announcement_binding(
            objects, nullptr, 0, request, bindings + selected * AB_WORDS, m[PM_ACTOR], slots)) {
        policy_fault(m, 9002);
        return true;
    }
    if (opening) {
        policy_spell_cost_begin_selected(
            h, objects, m, roots, bindings, lease, s, records, selected, slots);
        return true;
    }
    int participant =
        handle[2] == PF_PAY_EXTRA || m[PM_MODE] == PMODE_OR_COST_CHOOSE ? 0 : handle[3];
    if (m[PM_MODE] == PMODE_OR_COST_CHOOSE) {
        if (handle[2] != PF_CONFIRM || handle[3] != source ||
            (handle[4] != SPELL_COST_CHOICE_SACRIFICE &&
                handle[4] != SPELL_COST_CHOICE_PAY_GENERIC)) {
            policy_fault(m, 9002);
            return true;
        }
        request[ANN_COST_CHOICE] = handle[4];
        if (handle[4] == SPELL_COST_CHOICE_SACRIFICE) {
            m[PM_MODE] = PMODE_OR_COST_SACRIFICE;
        } else {
            s[CP_TARGETING] = 1;
            m[PM_MODE] = PMODE_CAST_TARGET;
        }
    } else {
        if (participant < 0 || participant >= slots ||
            !domain[participant * PD_COST_WORDS + PD_COST_ACCEPTED] ||
            (participant && (domain[participant * PD_COST_WORDS + PD_COST_INCARNATION] !=
                                    objects[participant * OBJECT_WORDS + F_INCARNATION] ||
                                domain[participant * PD_COST_WORDS + PD_COST_DEFINITION] !=
                                    objects[participant * OBJECT_WORDS + F_DEFINITION]))) {
            policy_fault(m, 9002);
            return true;
        }
        if (m[PM_MODE] == PMODE_FLASHBACK_DISCARD) {
            if (handle[2] != PF_DISCARD || !participant ||
                handle[4] != objects[participant * OBJECT_WORDS + F_INCARNATION]) {
                policy_fault(m, 9002);
                return true;
            }
            request[ANN_DISCARD_SLOT] = participant;
            request[ANN_DISCARD_INCARNATION] = handle[4];
            for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
                announcements[word] = request[word];
            }
            s[CP_TARGETING] = 0;
            policy_bind_announcement(h, m, request, bindings + selected * AB_WORDS, s);
            ++m[PM_COMPONENTS];
            policy_cast_command(h, m, command, CMD_BEGIN_ANNOUNCEMENT, m[PM_ACTOR]);
            ++m[PM_REQUEST];
            ++m[PM_SEMANTIC_DECISIONS];
            return true;
        } else if (m[PM_MODE] == PMODE_OR_COST_SACRIFICE) {
            request[ANN_SACRIFICE_SLOT] = participant;
            request[ANN_SACRIFICE_INCARNATION] =
                objects[participant * OBJECT_WORDS + F_INCARNATION];
        } else {
            request[ANN_BEHOLD_SLOT] = participant;
            request[ANN_BEHOLD_INCARNATION] =
                participant ? objects[participant * OBJECT_WORDS + F_INCARNATION] : 0;
            request[ANN_BEHOLD_DEFINITION] =
                participant && objects[participant * OBJECT_WORDS + F_ZONE] == Z_HAND
                    ? objects[participant * OBJECT_WORDS + F_DEFINITION]
                    : 0;
        }
        s[CP_TARGETING] = 1;
        m[PM_MODE] = PMODE_CAST_TARGET;
    }
    ++m[PM_COMPONENTS];
    request[ANN_TARGET] = request[ANN_TARGET_INCARNATION] = 0;
    s[CP_TARGET_SLOT] = s[CP_TARGET_INCARNATION] = 0;
    m[PM_CURSOR] = source;
    m[PM_STATUS] = 1;
    m[PM_OFFER_COUNT] = 0;
    ++m[PM_REQUEST];
    ++m[PM_DECISION_ID];
    ++m[PM_SEMANTIC_DECISIONS];
    s[CP_MENU_REQUEST] = m[PM_REQUEST];
    s[CP_MENU_STEPS] = h[H_STEPS];
    return true;
}
