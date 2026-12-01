// Actual model-selected payment constructor, using native facts and route guards.
__device__ bool policy_mana_remaining(
    const int *state, const int *context, const int *reservations, int actor, int *remaining) {
    for (int word = 0; word < BUNDLE_CONTEXT_WORDS; ++word) {
        remaining[word] = context[word];
    }
    for (int unit = 0; unit < state[CP_COUNT]; ++unit) {
        if (!(state[CP_PAID] & (1u << unit))) {
            if (reservations[unit * MR_WORDS + MR_KIND]) {
                return false;
            }
            continue;
        }
        const int *reserved = reservations + unit * MR_WORDS;
        if (reserved[MR_KIND] == MANA_KIND_CONVOKE) {
            continue;
        }
        int color = reserved[MR_COLOR], restriction = reserved[MR_RESTRICTION];
        if (!reserved[MR_KIND] || color < 0 || color >= 6 || restriction < 0 || restriction > 3) {
            return false;
        }
        if (!restriction) {
            if (--remaining[7 + color] < 0) {
                return false;
            }
        } else {
            int lot = reserved[MR_LOT];
            if (lot < 0 || lot >= RESTRICTED_MANA_LOTS) {
                return false;
            }
            int *row = remaining + 13 + lot * 5;
            if (row[0] != actor || row[1] != color || row[2] != restriction || --row[4] < 0) {
                return false;
            }
        }
    }
    return true;
}

__device__ bool policy_mana_take(int *context, int actor, int color, int restriction, int lot) {
    if (!restriction) {
        return --context[7 + color] >= 0;
    }
    if (lot < 0 || lot >= RESTRICTED_MANA_LOTS) {
        return false;
    }
    int *row = context + 13 + lot * 5;
    return row[0] == actor && row[1] == color && row[2] == restriction && --row[4] >= 0;
}

__device__ bool policy_mana_add(int *context, int actor, int color, int amount, int restriction) {
    if (!amount) {
        return true;
    }
    if (amount < 0) {
        return false;
    }
    if (!restriction) {
        if (context[7 + color] > 2147483647 - amount) {
            return false;
        }
        context[7 + color] += amount;
        return true;
    }
    int selected = -1;
    for (int lot = 0; lot < RESTRICTED_MANA_LOTS; ++lot) {
        int *row = context + 13 + lot * 5;
        if (row[3] && row[0] == actor && row[1] == color && row[2] == restriction) {
            selected = lot;
            break;
        }
        if (!row[3]) {
            selected = lot;
        }
    }
    if (selected < 0) {
        return false;
    }
    int *row = context + 13 + selected * 5;
    if (!row[3]) {
        row[0] = actor;
        row[1] = color;
        row[2] = restriction;
        row[4] = 0;
    }
    if (row[3] > 2147483647 - amount) {
        return false;
    }
    row[3] += amount;
    row[4] += context[3 + restriction] ? amount : 0;
    return true;
}

// This is a current resource candidate, never a counterfactual native FOUND.
// Actual FLOAT is queried, committed once and observed before rebuilding again.
__device__ int policy_mana_feasible(const int *state, const int *view, const int *requests,
    const int *outcomes, const int *facts, int route_count, const signed char *allowed, int slots,
    int unit, int excluded_source, int &budget, const int *convoke = nullptr) {
    int masks[BF_UNITS], count = 0;
    for (int index = 0; index < state[CP_COUNT]; ++index) {
        if (!(state[CP_PAID] & (1u << index)) && index != unit) {
            masks[count++] =
                state[CP_MASK0 + index] | (convoke && index < state[CP_INVOICE0] ? 64 : 0);
        }
    }
    int result[3], assignments[BF_UNITS * BF_UNIT_WORDS];
    bf_solve(masks, count, requests, outcomes, facts, route_count, view, slots, budget, result,
        assignments, nullptr, -1, allowed, excluded_source, convoke);
    budget -= result[1];
    return result[0];
}

__device__ bool policy_mana_offer(
    int *meta, int *offers, int *domain, bool frozen, int &count, const int *values) {
    if (count >= POLICY_OFFERS) {
        policy_fault(meta, 9008);
        return false;
    }
    for (int prior = 0; prior < count; ++prior) {
        const int *entry = domain + prior * MD_WORDS;
        if (entry[MD_FAMILY] == values[MD_FAMILY] && entry[MD_SOURCE] == values[MD_SOURCE] &&
            entry[MD_OPERAND] == values[MD_OPERAND]) {
            policy_fault(meta, 9008); // An ambiguous model operand cannot pick a hidden profile.
            return false;
        }
    }
    if (frozen) {
        for (int word = 0; word < MD_WORDS; ++word) {
            if (domain[count * MD_WORDS + word] != values[word]) {
                policy_fault(meta, 9002);
                return false;
            }
        }
    } else {
        for (int word = 0; word < MD_WORDS; ++word) {
            domain[count * MD_WORDS + word] = values[word];
        }
        offers[count * 3] = values[MD_FAMILY];
        offers[count * 3 + 1] = values[MD_SOURCE];
        offers[count * 3 + 2] = values[MD_OPERAND];
    }
    ++count;
    return true;
}

extern "C" __global__ void policy_mana_locked_request(const int *headers, const int *states,
    int *requests, int *players, int *transactions, int games) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    const int *header = headers + game * HEADER_WORDS;
    const int *state = states + game * CP_WORDS;
    int *request = requests + game * ANNOUNCEMENT_WORDS;
    for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
        request[word] = 0;
    }
    transactions[game] = state[CP_EXPECTED_FRAME];
    players[game] = state[CP_ACTOR];
    if (header[H_MODE] == M_ANNOUNCEMENT && state[CP_FRAME] &&
        header[H_COMMAND] == header[H_COMMAND_COUNT]) {
        request[ANN_KIND] = ANN_KIND_PAY_COST;
        request[ANN_SLOT] = state[CP_SOURCE];
        request[ANN_INCARNATION] = state[CP_SOURCE_INCARNATION];
        request[ANN_MANA_CHOICE] = -1;
    }
}

extern "C" __global__ void policy_mana_locked_mask(
    const int *outcomes, signed char *allowed, int rows) {
    int row = blockIdx.x * blockDim.x + threadIdx.x;
    if (row >= rows) {
        return;
    }
    const int *outcome = outcomes + row * 3;
    allowed[row] = outcome[0] && !outcome[1]                              ? 1
                   : outcome[1] == ERR_COMMAND || outcome[1] == ERR_STALE ? 0
                                                                          : -1;
}

extern "C" __global__ void policy_mana_menu(const int *headers, const int *objects,
    const int *contexts, const int *context_outcomes, const int *source_requests,
    const int *source_outcomes, const int *source_facts, const int *summary,
    const signed char *allowed, int source_capacity, int *all_control, const int *all_chunks,
    const int *all_reservations, int *all_states, int *all_meta, int *all_offers, int *all_domain,
    int games, int slots, int max_nodes, const int *convoke_masks = nullptr,
    const int *convoke_outcomes = nullptr) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    const int *header = headers + game * HEADER_WORDS;
    int *meta = all_meta + game * PM_WORDS;
    int *state = all_states + game * CP_WORDS;
    int *control = all_control + game * MC_WORDS;
    if (meta[PM_ERROR] || header[H_COMMAND] != header[H_COMMAND_COUNT] ||
        header[H_MODE] != M_ANNOUNCEMENT) {
        return;
    }
    // A genuine policy-selected constructor lease is required before publishing
    // provenance errors, preserving host-BEGIN/fresh-bridge's original9002.
    if (!state[CP_EXPECTED_FRAME] || state[CP_SELECTED_REQUEST] < 0 ||
        state[CP_EXPECTED_FRAME] != header[H_ANNOUNCEMENT_FRAME]) {
        policy_fault(meta, 9002);
        return;
    }
    if (!control[MC_KNOWN] || control[MC_ERROR] || !context_outcomes[game * 3] ||
        summary[game * 3 + 1] || summary[game * 3] < 0 || summary[game * 3] > source_capacity) {
        policy_fault(meta, 9008);
        return;
    }
    const int *convoke = state[CP_KIND] == ANN_KIND_CAST && convoke_masks
                             ? convoke_masks + (long long)game * slots
                             : nullptr;
    if (convoke && !bf_accepted(convoke_outcomes, game)) {
        policy_fault(meta, 9008);
        return;
    }
    int actor = state[CP_ACTOR], route_count = summary[game * 3];
    if (control[MC_FRAME] && control[MC_FRAME] != state[CP_FRAME]) {
        policy_fault(meta, 9002);
        return;
    }
    control[MC_FRAME] = state[CP_FRAME];
    control[MC_ACTOR] = actor;
    control[MC_SOURCE] = state[CP_SOURCE];
    control[MC_INCARNATION] = state[CP_SOURCE_INCARNATION];
    const int *chunks = all_chunks + game * POLICY_MANA_CHUNKS * MK_WORDS;
    const int *reservations = all_reservations + game * POLICY_COST_UNITS * MR_WORDS;
    int remaining[BUNDLE_CONTEXT_WORDS];
    const int *context = contexts + game * BUNDLE_CONTEXT_WORDS;
    if (!policy_mana_remaining(state, context, reservations, actor, remaining)) {
        policy_fault(meta, 9008);
        return;
    }
    if ((unsigned)state[CP_PAID] == ((1u << state[CP_COUNT]) - 1)) {
        return; // Exact query15 precedes queueing the actual COMPLETE below.
    }
    const int *requests = source_requests + (long long)game * source_capacity * ANNOUNCEMENT_WORDS;
    const int *outcomes = source_outcomes + (long long)game * source_capacity * 3;
    const int *facts = source_facts + (long long)game * source_capacity * 5;
    const signed char *compatible = allowed + (long long)game * source_capacity;
    bool frozen = control[MC_MENU_REQUEST] == meta[PM_REQUEST] &&
                  control[MC_MENU_STEPS] == header[H_STEPS] && !state[CP_DIRTY] &&
                  meta[PM_STATUS] == 1;
    int *offers = all_offers + game * POLICY_OFFERS * 3;
    int *domain = all_domain + game * POLICY_OFFERS * MD_WORDS;
    int count = 0, budget = max_nodes;
    for (int unit = 0; unit < state[CP_COUNT]; ++unit) {
        if (state[CP_PAID] & (1u << unit)) {
            continue;
        }
        for (int color = 0; color < 6; ++color) {
            if (!(state[CP_MASK0 + unit] & (1 << color))) {
                continue;
            }
            int ordinary = remaining[7 + color];
            for (int chunk = 0; chunk < POLICY_MANA_CHUNKS; ++chunk) {
                const int *item = chunks + chunk * MK_WORDS;
                if (item[MK_ACTIVE] && item[MK_OWNER] == actor && item[MK_COLOR] == color &&
                    !item[MK_RESTRICTION]) {
                    ordinary -= item[MK_AMOUNT] - item[MK_RESERVED];
                }
            }
            if (ordinary < 0) {
                policy_fault(meta, 9008);
                return;
            }
            for (int provider = -1; provider < POLICY_MANA_CHUNKS; ++provider) {
                const int *chunk = provider < 0 ? nullptr : chunks + provider * MK_WORDS;
                int restriction = chunk ? chunk[MK_RESTRICTION] : 0;
                int amount = chunk ? chunk[MK_AMOUNT] - chunk[MK_RESERVED] : ordinary;
                if (chunk &&
                    (!chunk[MK_ACTIVE] || chunk[MK_OWNER] != actor || chunk[MK_COLOR] != color)) {
                    continue;
                }
                if (amount <= 0 || restriction < 0 || restriction > 3 ||
                    !context[3 + restriction]) {
                    continue;
                }
                if (chunk && chunk[MK_PHYSICAL_KIND] == MPK_UNKNOWN) {
                    int producer = chunk[MK_SOURCE];
                    if (producer <= 0 || producer >= slots ||
                        objects[((long long)game * slots + producer) * OBJECT_WORDS +
                                F_INCARNATION] != chunk[MK_INCARNATION]) {
                        policy_fault(
                            meta, 9008); // No native physical proof for a departed producer.
                        return;
                    }
                }
                int lot = -1;
                if (restriction) {
                    for (int index = 0; index < 4; ++index) {
                        const int *row = context + 13 + index * 5;
                        if (row[0] == actor && row[1] == color && row[2] == restriction && row[3]) {
                            lot = index;
                        }
                    }
                }
                int view[BUNDLE_CONTEXT_WORDS];
                for (int word = 0; word < BUNDLE_CONTEXT_WORDS; ++word) {
                    view[word] = remaining[word];
                }
                if (!policy_mana_take(view, actor, color, restriction, lot)) {
                    policy_fault(meta, 9008);
                    return;
                }
                int result = policy_mana_feasible(state, view, requests, outcomes, facts,
                    route_count, compatible, slots, unit, 0, budget, convoke);
                if (result < 0) {
                    policy_fault(meta, 9008);
                    return;
                }
                if (!result) {
                    continue;
                }
                int values[MD_WORDS] = {};
                values[MD_FAMILY] = PF_PAY;
                values[MD_SOURCE] = chunk ? -provider - 1 : 0;
                values[MD_OPERAND] = unit * 8 + color + 1;
                values[MD_COLOR] = color;
                values[MD_UNIT] = unit;
                values[MD_CHUNK] = provider;
                values[MD_CHUNK_GENERATION] = chunk ? chunk[MK_GENERATION] : 0;
                values[MD_LOT] = lot;
                values[MD_RESTRICTION] = restriction;
                values[MD_LEDGER_GENERATION] = control[MC_LEDGER_GENERATION];
                values[MD_AMOUNT] = amount;
                if (chunk) {
                    values[MD_NATIVE_ABILITY] = chunk[MK_NATIVE_ABILITY];
                    values[MD_ORIGINAL_ABILITY] = chunk[MK_ORIGINAL_ABILITY];
                    values[MD_SOURCE_INCARNATION] = chunk[MK_INCARNATION];
                    values[MD_DEFINITION] = chunk[MK_DEFINITION];
                    values[MD_ROLE] = chunk[MK_ROLE];
                }
                if (!policy_mana_offer(meta, offers, domain, frozen, count, values)) {
                    return;
                }
            }
        }
    }
    for (int route = 0; route < route_count; ++route) {
        if (!bf_accepted(outcomes, route)) {
            int error = outcomes[route * 3 + 1];
            if (error != ERR_COMMAND && error != ERR_STALE) {
                policy_fault(meta, 9008);
                return;
            }
            continue;
        }
        if (compatible[route] < 0) {
            policy_fault(meta, 9008);
            return;
        }
        if (!compatible[route]) {
            continue;
        }
        const int *request = requests + route * ANNOUNCEMENT_WORDS;
        const int *production = facts + route * 5;
        int slot = request[ANN_SLOT], ability = request[ANN_ABILITY];
        int color = production[0], amount = production[1], restriction = production[2],
            bonus = production[3];
        int definition = objects[((long long)game * slots + slot) * OBJECT_WORDS + F_DEFINITION];
        bool direct = amount == 1 && !production[4] &&
                      policy_mana_direct_role(definition, ability, color, context) &&
                      context[3 + restriction];
        int float_ability = policy_mana_float_role(definition, ability);
        // The printed FLOAT role is suppressed by bonus when its direct
        // role remains available. Bonus-only restricted production is explicit new coverage.
        bool direct_symbol = false;
        for (int unit = 0; unit < state[CP_COUNT]; ++unit) {
            direct_symbol |= direct && !(state[CP_PAID] & (1u << unit)) &&
                             (state[CP_MASK0 + unit] & (1 << color));
        }
        if (!float_ability && !direct) {
            policy_fault(meta, 9008); // A missing original/new role contract is explicit.
            return;
        }
        bool floating = float_ability && (!bonus || ability == 1471 || !direct_symbol);
        if (floating && amount > 0) {
            bool room = false;
            for (int chunk = 0; chunk < POLICY_MANA_CHUNKS; ++chunk) {
                room |= !chunks[chunk * MK_WORDS + MK_ACTIVE];
            }
            if (!room) {
                policy_fault(meta, 9008);
                return;
            }
        }
        for (int unit = -1; unit < state[CP_COUNT]; ++unit) {
            bool is_float = unit < 0;
            if (is_float ? !floating
                         : !direct || (state[CP_PAID] & (1u << unit)) ||
                               !(state[CP_MASK0 + unit] & (1 << color))) {
                continue;
            }
            int view[BUNDLE_CONTEXT_WORDS];
            for (int word = 0; word < BUNDLE_CONTEXT_WORDS; ++word) {
                view[word] = remaining[word];
            }
            if ((is_float && !policy_mana_add(view, actor, color, amount, restriction)) ||
                !policy_mana_add(view, actor, 3, bonus, MR_NONE)) {
                policy_fault(meta, 9008);
                return;
            }
            int result = policy_mana_feasible(state, view, requests, outcomes, facts, route_count,
                compatible, slots, unit, slot, budget, convoke);
            if (result < 0) {
                policy_fault(meta, 9008);
                return;
            }
            if (!result) {
                continue;
            }
            int values[MD_WORDS] = {};
            values[MD_FAMILY] = is_float ? PF_FLOAT : PF_PAY;
            values[MD_SOURCE] = slot;
            values[MD_OPERAND] = is_float ? float_ability * 8 + color + 1 : unit * 8 + color + 1;
            values[MD_NATIVE_ABILITY] = ability;
            values[MD_SOURCE_INCARNATION] = request[ANN_INCARNATION];
            values[MD_DEFINITION] = definition;
            values[MD_COLOR] = color;
            values[MD_UNIT] = unit;
            values[MD_CHUNK] = values[MD_LOT] = -1;
            values[MD_RESTRICTION] = restriction;
            values[MD_LEDGER_GENERATION] = control[MC_LEDGER_GENERATION];
            values[MD_ORIGINAL_ABILITY] = is_float ? float_ability : 0;
            values[MD_ROLE] =
                is_float ? ability == 1471 ? MANA_ROLE_EMRAKUL : MANA_ROLE_FLOAT : MANA_ROLE_DIRECT;
            values[MD_AMOUNT] = amount;
            values[MD_BONUS] = bonus;
            values[MD_ROUTE] = route;
            if (!policy_mana_offer(meta, offers, domain, frozen, count, values)) {
                return;
            }
        }
    }
    if (convoke) {
        for (int slot = 1; slot < slots; ++slot) {
            if (convoke[slot] < 0) {
                policy_fault(meta, 9008);
                return;
            }
            for (int unit = 0; unit < state[CP_COUNT]; ++unit) {
                if (state[CP_PAID] & (1u << unit)) {
                    continue;
                }
                for (int color = 0; color < 7; ++color) {
                    bool generic = unit < state[CP_INVOICE0];
                    if (!(convoke[slot] & (1 << color)) ||
                        (generic ? color != 6
                                 : color == 6 || !(state[CP_MASK0 + unit] & (1 << color)))) {
                        continue;
                    }
                    int result = policy_mana_feasible(state, remaining, requests, outcomes, facts,
                        route_count, compatible, slots, unit, slot, budget, convoke);
                    if (result < 0) {
                        policy_fault(meta, 9008);
                        return;
                    }
                    if (!result) {
                        continue;
                    }
                    int values[MD_WORDS] = {};
                    values[MD_FAMILY] = PF_CONVOKE;
                    values[MD_SOURCE] = slot;
                    values[MD_OPERAND] = unit * 8 + (color == 6 ? 7 : color + 1);
                    values[MD_COLOR] = color;
                    values[MD_UNIT] = unit;
                    values[MD_SOURCE_INCARNATION] =
                        objects[((long long)game * slots + slot) * OBJECT_WORDS + F_INCARNATION];
                    values[MD_DEFINITION] =
                        objects[((long long)game * slots + slot) * OBJECT_WORDS + F_DEFINITION];
                    values[MD_LEDGER_GENERATION] = control[MC_LEDGER_GENERATION];
                    if (!policy_mana_offer(meta, offers, domain, frozen, count, values)) {
                        return;
                    }
                }
            }
        }
    }
    if (!count) {
        policy_fault(meta, 9010);
        return;
    }
    if (frozen) {
        if (count != meta[PM_OFFER_COUNT]) {
            policy_fault(meta, 9002);
        }
        return;
    }
    meta[PM_STATUS] = 1;
    meta[PM_OFFER_COUNT] = count;
    meta[PM_TURN] = header[H_TURN];
    meta[PM_STEP] = header[H_TURN_STEP];
    meta[PM_BOUNDARY_STEPS] = header[H_STEPS];
    ++meta[PM_REQUEST];
    ++meta[PM_DECISION_ID];
    state[CP_DIRTY] = 0;
    state[CP_MENU_REQUEST] = control[MC_MENU_REQUEST] = meta[PM_REQUEST];
    state[CP_MENU_STEPS] = control[MC_MENU_STEPS] = header[H_STEPS];
    control[MC_MENU_TURN] = header[H_TURN];
    control[MC_MENU_STEP] = header[H_TURN_STEP];
}

extern "C" __global__ void policy_mana_completion_request(const int *headers, const int *states,
    const int *controls, const int *all_reservations, const int *original_rms,
    int original_capacity, int *all_rms, int rms_capacity, int *all_requests, int *players,
    int *transactions, int *all_meta, int games) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    const int *header = headers + game * HEADER_WORDS;
    const int *state = states + game * CP_WORDS;
    const int *control = controls + game * MC_WORDS;
    int *meta = all_meta + game * PM_WORDS;
    int *request = all_requests + game * ANNOUNCEMENT_WORDS;
    int *rms = all_rms + game * rms_capacity * RESTRICTED_SPEND_WORDS;
    for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
        request[word] = 0;
    }
    for (int row = 0; row < rms_capacity; ++row) {
        for (int word = 0; word < RESTRICTED_SPEND_WORDS; ++word) {
            rms[row * RESTRICTED_SPEND_WORDS + word] =
                row < original_capacity
                    ? original_rms[(game * original_capacity + row) * RESTRICTED_SPEND_WORDS + word]
                    : 0;
        }
    }
    players[game] = state[CP_ACTOR];
    transactions[game] = state[CP_EXPECTED_FRAME];
    if (meta[PM_ERROR] || !control[MC_KNOWN] || control[MC_ERROR] || !state[CP_FRAME] ||
        state[CP_COUNT] < 0 || state[CP_COUNT] > POLICY_COST_UNITS ||
        (unsigned)state[CP_PAID] != ((1u << state[CP_COUNT]) - 1) ||
        header[H_MODE] != M_ANNOUNCEMENT) {
        return;
    }
    if (!state[CP_EXPECTED_FRAME] || control[MC_FRAME] != header[H_ANNOUNCEMENT_FRAME]) {
        policy_fault(meta, 9002);
        return;
    }
    for (int word = 0; word < rms_capacity * RESTRICTED_SPEND_WORDS; ++word) {
        rms[word] = 0;
    }
    const int *reservations = all_reservations + game * POLICY_COST_UNITS * MR_WORDS;
    int counts[6] = {}, used = 0;
    for (int unit = 0; unit < state[CP_COUNT]; ++unit) {
        const int *reserved = reservations + unit * MR_WORDS;
        if (reserved[MR_KIND] == MANA_KIND_CONVOKE) {
            continue;
        }
        int color = reserved[MR_COLOR], restriction = reserved[MR_RESTRICTION];
        if (!reserved[MR_KIND] || color < 0 || color >= 6 || restriction < 0 || restriction > 3) {
            policy_fault(meta, 9008);
            return;
        }
        ++counts[color];
        if (!restriction) {
            continue;
        }
        int row = 0;
        for (; row < used; ++row) {
            if (rms[row * RESTRICTED_SPEND_WORDS + RMS_COLOR] == color &&
                rms[row * RESTRICTED_SPEND_WORDS + RMS_RESTRICTION] == restriction) {
                break;
            }
        }
        if (row == used) {
            if (used == RESTRICTED_MANA_LOTS || used == rms_capacity) {
                policy_fault(meta, 9008);
                return;
            }
            ++used;
            rms[row * RESTRICTED_SPEND_WORDS + RMS_COLOR] = color;
            rms[row * RESTRICTED_SPEND_WORDS + RMS_RESTRICTION] = restriction;
        }
        ++rms[row * RESTRICTED_SPEND_WORDS + RMS_AMOUNT];
    }
    for (int color = 0; color < 6; ++color) {
        if (counts[color] != state[CP_SPEND0 + color]) {
            policy_fault(meta, 9008);
            return;
        }
        request[ANN_WHITE + color] = counts[color];
    }
    request[ANN_KIND] = header[H_COMMAND] == header[H_COMMAND_COUNT] ? ANN_KIND_PAY_COST : 0;
    request[ANN_SLOT] = state[CP_SOURCE];
    request[ANN_INCARNATION] = state[CP_SOURCE_INCARNATION];
    request[ANN_MANA_CHOICE] = -1;
    request[ANN_RESTRICTED_COUNT] = used;
}

extern "C" __global__ void policy_mana_queue_completion(int *headers, const int *requests,
    const int *outcomes, int *controls, int *states, int *all_meta, int *announcements,
    int announcement_capacity, int *commands, int games) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    int *header = headers + game * HEADER_WORDS;
    int *meta = all_meta + game * PM_WORDS;
    int *control = controls + game * MC_WORDS;
    int *state = states + game * CP_WORDS;
    const int *request = requests + game * ANNOUNCEMENT_WORDS;
    if (meta[PM_ERROR] || !request[ANN_KIND] || header[H_COMMAND] != header[H_COMMAND_COUNT]) {
        return;
    }
    if (!outcomes[game * 3] || outcomes[game * 3 + 1]) {
        policy_fault(
            meta, 9008); // Exact native refusal is unavailable, never a queued illegal action.
        return;
    }
    for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
        announcements[game * announcement_capacity * ANNOUNCEMENT_WORDS + word] = request[word];
    }
    control[MC_PENDING_KIND] = MANA_KIND_COMPLETE;
    control[MC_PENDING_FRAME] = state[CP_EXPECTED_FRAME];
    control[MC_COMPLETION_REQUEST] = control[MC_PENDING_REQUEST] = meta[PM_REQUEST];
    policy_cast_command(header, meta, commands + game * COMMANDS * COMMAND_WORDS,
        CMD_COMPLETE_ANNOUNCEMENT, state[CP_ACTOR]);
    ++meta[PM_REQUEST];
    state[CP_DIRTY] = 1;
}

__device__ bool policy_mana_select(int *header, const int *objects, int *meta, const int *handle,
    int selected, int *state, int *control, int *chunks, int *reservations, const int *domain,
    int *announcement, int *commands, const int *source_requests, int source_capacity, int slots) {
    if (header[H_MODE] != M_ANNOUNCEMENT ||
        (handle[2] != PF_PAY && handle[2] != PF_FLOAT && handle[2] != PF_CONVOKE)) {
        return false;
    }
    const int *choice = nullptr;
    for (int item = 0; item < meta[PM_OFFER_COUNT]; ++item) {
        const int *candidate = domain + item * MD_WORDS;
        if (candidate[MD_FAMILY] == handle[2] && candidate[MD_SOURCE] == handle[3] &&
            candidate[MD_OPERAND] == handle[4]) {
            choice = candidate;
            break;
        }
    }
    if (!choice) {
        policy_fault(meta, 9002);
        return true;
    }
    if (choice[MD_FAMILY] != handle[2] || choice[MD_SOURCE] != handle[3] ||
        choice[MD_OPERAND] != handle[4] || control[MC_MENU_REQUEST] != meta[PM_REQUEST] ||
        control[MC_MENU_STEPS] != header[H_STEPS] ||
        choice[MD_LEDGER_GENERATION] != control[MC_LEDGER_GENERATION] ||
        control[MC_FRAME] != header[H_ANNOUNCEMENT_FRAME] || control[MC_PENDING_KIND]) {
        policy_fault(meta, 9002);
        return true;
    }
    int unit = choice[MD_UNIT], color = choice[MD_COLOR], source = choice[MD_SOURCE];
    if (handle[2] == PF_PAY &&
        (unit < 0 || unit >= state[CP_COUNT] || color < 0 || color >= 6 ||
            (state[CP_PAID] & (1u << unit)) || !(state[CP_MASK0 + unit] & (1 << color)))) {
        policy_fault(meta, 9001);
        return true;
    }
    if (handle[2] == PF_CONVOKE) {
        if (unit < 0 || unit >= state[CP_COUNT] || source <= 0 || source >= slots || color < 0 ||
            color > 6 || color == 5 || (state[CP_PAID] & (1u << unit)) ||
            objects[source * OBJECT_WORDS + F_INCARNATION] != choice[MD_SOURCE_INCARNATION] ||
            objects[source * OBJECT_WORDS + F_DEFINITION] != choice[MD_DEFINITION]) {
            policy_fault(meta, 9002);
            return true;
        }
        int *reserved = reservations + unit * MR_WORDS;
        reserved[MR_KIND] = MANA_KIND_CONVOKE;
        reserved[MR_COLOR] = color;
        reserved[MR_SOURCE] = source;
        reserved[MR_INCARNATION] = choice[MD_SOURCE_INCARNATION];
        reserved[MR_DEFINITION] = choice[MD_DEFINITION];
        state[CP_PAID] |= 1u << unit;
        state[CP_DIRTY] = 1;
        meta[PM_STATUS] = 1;
        policy_mana_bump(control);
        ++meta[PM_REQUEST];
        ++meta[PM_SEMANTIC_DECISIONS];
        return true;
    }
    if (source > 0) {
        if (source >= slots ||
            objects[source * OBJECT_WORDS + F_INCARNATION] != choice[MD_SOURCE_INCARNATION] ||
            objects[source * OBJECT_WORDS + F_DEFINITION] != choice[MD_DEFINITION]) {
            policy_fault(meta, 9002);
            return true;
        }
        int route = choice[MD_ROUTE];
        if (route < 0 || route >= source_capacity) {
            policy_fault(meta, 9002);
            return true;
        }
        const int *request = source_requests + route * ANNOUNCEMENT_WORDS;
        if (request[ANN_SLOT] != source ||
            request[ANN_INCARNATION] != choice[MD_SOURCE_INCARNATION] ||
            request[ANN_ABILITY] != choice[MD_NATIVE_ABILITY]) {
            policy_fault(meta, 9002);
            return true;
        }
        for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
            announcement[word] = request[word];
        }
        control[MC_PENDING_KIND] = handle[2] == PF_FLOAT ? MANA_KIND_FLOAT : MANA_KIND_DIRECT;
        control[MC_PENDING_SLOT] = source;
        control[MC_PENDING_INCARNATION] = choice[MD_SOURCE_INCARNATION];
        control[MC_PENDING_DEFINITION] = choice[MD_DEFINITION];
        control[MC_PENDING_ABILITY] = choice[MD_NATIVE_ABILITY];
        control[MC_PENDING_COLOR] = color;
        control[MC_PENDING_RESTRICTION] = choice[MD_RESTRICTION];
        control[MC_PENDING_ORIGINAL_ABILITY] = choice[MD_ORIGINAL_ABILITY];
        control[MC_PENDING_ROLE] = choice[MD_ROLE];
        control[MC_PENDING_UNIT] = unit;
        control[MC_PENDING_AMOUNT] = choice[MD_AMOUNT];
        control[MC_PENDING_BONUS] = choice[MD_BONUS];
        control[MC_PENDING_FRAME] = control[MC_FRAME];
        control[MC_PENDING_REQUEST] = meta[PM_REQUEST];
        policy_cast_command(header, meta, commands, CMD_ANNOUNCE, meta[PM_ACTOR]);
    } else {
        int chunk = choice[MD_CHUNK];
        if (source < 0) {
            if (chunk < 0 || chunk >= POLICY_MANA_CHUNKS || source != -chunk - 1) {
                policy_fault(meta, 9002);
                return true;
            }
            int *item = chunks + chunk * MK_WORDS;
            if (!item[MK_ACTIVE] || item[MK_GENERATION] != choice[MD_CHUNK_GENERATION] ||
                item[MK_AMOUNT] <= item[MK_RESERVED]) {
                policy_fault(meta, 9002);
                return true;
            }
            ++item[MK_RESERVED];
        }
        int *reserved = reservations + unit * MR_WORDS;
        reserved[MR_KIND] = source < 0 ? MANA_KIND_TRACKED : MANA_KIND_ORDINARY;
        reserved[MR_COLOR] = color;
        reserved[MR_CHUNK] = chunk;
        reserved[MR_CHUNK_GENERATION] = choice[MD_CHUNK_GENERATION];
        reserved[MR_LOT] = choice[MD_LOT];
        reserved[MR_RESTRICTION] = choice[MD_RESTRICTION];
        state[CP_PAID] |= 1u << unit;
        ++state[CP_SPEND0 + color];
        meta[PM_STATUS] = 1;
        policy_mana_bump(control);
    }
    state[CP_DIRTY] = 1;
    ++meta[PM_REQUEST];
    ++meta[PM_SEMANTIC_DECISIONS];
    return true;
}

// Reconstruct selected contribution rows for native22/15 and actual COMPLETE.
// Never tap a creature early or reserve any mana for a convoke substitution.
extern "C" __global__ void policy_mana_convoke_request(const int *states, const int *reservations,
    int *requests, int *payments, signed char *allowed, const int *source_requests,
    int source_capacity, int games, int final_request, int payment_capacity, int payment_offset) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    const int *state = states + game * CP_WORDS;
    int *request = requests + game * ANNOUNCEMENT_WORDS;
    request[ANN_CONVOKE_START] = request[ANN_CONVOKE_COUNT] = 0;
    if (state[CP_KIND] != ANN_KIND_CAST || !request[ANN_KIND]) {
        return;
    }
    for (int unit = 0; unit < state[CP_COUNT]; ++unit) {
        const int *reserved = reservations + (game * POLICY_COST_UNITS + unit) * MR_WORDS;
        if (reserved[MR_KIND] != MANA_KIND_CONVOKE) {
            continue;
        }
        int *row =
            payments + (game * payment_capacity + payment_offset + request[ANN_CONVOKE_COUNT]++) *
                           PAYMENT_SOURCE_WORDS;
        row[PAY_SLOT] = reserved[MR_SOURCE];
        row[PAY_INCARNATION] = reserved[MR_INCARNATION];
        row[PAY_ABILITY] = 0;
        row[PAY_MANA_CHOICE] = reserved[MR_COLOR] == 6 ? -1 : reserved[MR_COLOR];
        request[ANN_CONVOKE_START] = payment_offset;
        if (!final_request) {
            for (int route = 0; route < source_capacity; ++route) {
                if (source_requests[((long long)game * source_capacity + route) *
                                        ANNOUNCEMENT_WORDS +
                                    ANN_SLOT] == reserved[MR_SOURCE]) {
                    allowed[game * source_capacity + route] = 0;
                }
            }
        }
    }
}
