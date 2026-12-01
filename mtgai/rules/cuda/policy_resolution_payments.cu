// Derived R1/R2 constructor. Prefix choices reserve policy facts only; no fake
// CAST, native mode rewrite or intermediate gameplay mutation is performed.
__device__ bool policy_payment_window(const int *h) {
    return h[H_MODE] == M_UNLESS_PAYMENT ||
           (h[H_MODE] == M_OBJECT_CHOICE && h[H_CHOICE_KIND] == CHOICE_KIND_OPTIONAL_MANA_PAYMENT);
}

__device__ int policy_payment_related(const int *h, const int *stack) {
    if (h[H_MODE] != M_UNLESS_PAYMENT) {
        return -1;
    }
    int instance = stack[(h[H_STACK_COUNT] - 1) * FRAME_WORDS + FR_RELATED_STACK_INSTANCE];
    for (int row = 0; row + 1 < h[H_STACK_COUNT]; ++row) {
        if (stack[row * FRAME_WORDS + FR_INSTANCE] == instance) {
            return row;
        }
    }
    return -1;
}

__device__ bool policy_payment_frame(const int *h, const int *stack, const int *record) {
    if (!policy_payment_window(h) || h[H_MODE] != record[2] || h[H_STACK_COUNT] <= 0 ||
        h[H_STACK_COUNT] > QUEUE || h[H_PAYMENT_AMOUNT] != record[3] ||
        h[H_PAYMENT_PLAYER] != record[4] || h[H_CHOICE_REQUEST] != record[8]) {
        return false;
    }
    const int *frame = stack + (h[H_STACK_COUNT] - 1) * FRAME_WORDS;
    int related = policy_payment_related(h, stack);
    if (h[H_MODE] == M_UNLESS_PAYMENT && related < 0) {
        return false;
    }
    for (int word = 0; word < FRAME_WORDS; ++word) {
        if (record[RP_FRAME + word] != frame[word] ||
            record[RP_RELATED + word] != (related < 0 ? 0 : stack[related * FRAME_WORDS + word])) {
            return false;
        }
    }
    return true;
}

// Native resource contexts aggregate restricted mana by owner/color/restriction.
// Prefix units retain the original lot for witness materialization; newly added
// producer output is located in the evolving view only when reserving its unit.
__device__ int policy_payment_lot(const int *context, int actor, int color, int restriction) {
    if (!restriction) {
        return -1;
    }
    for (int lot = 0; lot < RESTRICTED_MANA_LOTS; ++lot) {
        const int *row = context + 13 + lot * 5;
        if (row[0] == actor && row[1] == color && row[2] == restriction && row[4] > 0) {
            return lot;
        }
    }
    return -1;
}

// Return remaining amounts for a selected producer or an original untracked/
// tracked pool provider. Each prefix unit retains its actual provenance choice.
__device__ int policy_payment_available(const int *record, const int *chunks,
    const int *reservations, const int *facts, int route, int provider, int color, int bonus) {
    int amount = 0;
    if (route >= 0) {
        const int *production = facts + route * 5;
        amount = bonus ? production[3] : bf_base(facts, record + 10, route);
    } else if (provider >= 0) {
        const int *chunk = chunks + provider * MK_WORDS;
        amount = chunk[MK_ACTIVE] && chunk[MK_OWNER] == record[4] && chunk[MK_COLOR] == color &&
                         chunk[MK_RESTRICTION] >= 0 && chunk[MK_RESTRICTION] <= 3 &&
                         record[10 + 3 + chunk[MK_RESTRICTION]]
                     ? chunk[MK_AMOUNT]
                     : 0;
    } else {
        amount = record[10 + 7 + color];
        for (int chunk = 0; chunk < POLICY_MANA_CHUNKS; ++chunk) {
            const int *item = chunks + chunk * MK_WORDS;
            if (item[MK_ACTIVE] && item[MK_OWNER] == record[4] && item[MK_COLOR] == color &&
                !item[MK_RESTRICTION]) {
                amount -= item[MK_AMOUNT];
            }
        }
    }
    for (int unit = 0; unit < record[RP_PAID]; ++unit) {
        const int *prior = record + RP_UNITS + unit * 4;
        const int *reservation = reservations + unit * MR_WORDS;
        if (route >= 0 ? prior[1] == route && prior[3] == bonus
                       : prior[1] < 0 && prior[0] == color &&
                             (provider >= 0 ? reservation[MR_KIND] == MANA_KIND_TRACKED &&
                                                  reservation[MR_CHUNK] == provider
                                            : reservation[MR_KIND] == MANA_KIND_ORDINARY)) {
            --amount;
        }
    }
    return amount;
}

extern "C" __global__ void policy_resolution_payment_candidates(const int *headers,
    const int *objects, const int *stacks, const int *domains, const int *source_requests,
    const int *source_outcomes, const int *source_facts, int capacity, const int *controls,
    const int *all_chunks, const int *all_reservations, int *all_records, int *all_meta,
    int *all_witnesses, int *all_payments, int *all_rms, int *all_commands, int *all_players,
    int *all_choices, int *all_counts, signed char *all_allowed, int games, int slots,
    int max_nodes, int query_rows) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    int *meta = all_meta + game * PM_WORDS;
    all_counts[game] = 0;
    for (int row = 0; row < query_rows; ++row) {
        all_witnesses[((long long)game * query_rows + row) * ANNOUNCEMENT_WORDS + ANN_KIND] = 0;
    }
    const int *h = headers + game * HEADER_WORDS;
    if (meta[PM_ERROR] || !policy_payment_window(h) || h[H_COMMAND] != h[H_COMMAND_COUNT]) {
        return;
    }
    const int *domain = domains + game * RP_DOMAIN_WORDS;
    if (domain[3] < 0) {
        return;
    }
    const int *control = controls + game * MC_WORDS;
    if (domain[1] || domain[3] < 0 || domain[3] > BF_UNITS || !control[MC_KNOWN] ||
        control[MC_ERROR] || domain[0] < 0 || domain[0] > capacity) {
        policy_fault(meta, 9008);
        return;
    }
    int *record = all_records + game * POLICY_RECORD_WORDS;
    const int *stack = stacks + game * QUEUE * FRAME_WORDS;
    const int *chunks = all_chunks + game * POLICY_MANA_CHUNKS * MK_WORDS;
    const int *reservations = all_reservations + game * POLICY_COST_UNITS * MR_WORDS;
    bool fresh = meta[PM_KIND] != POLICY_PAYMENT_KIND;
    if (fresh) {
        for (int word = 0; word < RP_DOMAIN_WORDS; ++word) {
            record[word] = domain[word];
        }
        record[RP_PAID] = record[RP_PENDING] = 0;
        record[RP_INITIALIZED] = 1380995377;
        record[RP_GENERATION] = control[MC_LEDGER_GENERATION];
        int related = policy_payment_related(h, stack);
        for (int word = 0; word < FRAME_WORDS; ++word) {
            record[RP_FRAME + word] = stack[(h[H_STACK_COUNT] - 1) * FRAME_WORDS + word];
            record[RP_RELATED + word] = related < 0 ? 0 : stack[related * FRAME_WORDS + word];
        }
        meta[PM_KIND] = POLICY_PAYMENT_KIND;
        meta[PM_MODE] = h[H_MODE] == M_UNLESS_PAYMENT ? PMODE_COUNTER_PAY : PMODE_OPTIONAL_PAY;
        meta[PM_CURSOR] = 0;
        meta[PM_COUNT] = domain[3];
    } else {
        bool same = policy_payment_frame(h, stack, record) &&
                    record[RP_INITIALIZED] == 1380995377 &&
                    record[RP_GENERATION] == control[MC_LEDGER_GENERATION];
        for (int word = 0; word < RP_DOMAIN_WORDS; ++word) {
            same &= record[word] == domain[word];
        }
        if (!same) {
            policy_fault(meta, 9002);
            return;
        }
    }
    int paid = record[RP_PAID], amount = record[3], count = 0;
    if (paid < 0 || paid > amount) {
        policy_fault(meta, 9002);
        return;
    }
    const int *requests = source_requests + (long long)game * capacity * ANNOUNCEMENT_WORDS;
    const int *outcomes = source_outcomes + (long long)game * capacity * 3;
    const int *facts = source_facts + (long long)game * capacity * 5;
    signed char *allowed = all_allowed + (long long)game * capacity;
    int remaining[33];
    for (int word = 0; word < 33; ++word) {
        remaining[word] = record[10 + word];
    }
    for (int route = 0; route < domain[0]; ++route) {
        allowed[route] = 1;
    }
    for (int unit = 0; unit < paid; ++unit) {
        const int *assignment = record + RP_UNITS + unit * 4;
        int route = assignment[1];
        if (route >= 0) {
            if (route >= domain[0]) {
                policy_fault(meta, 9002);
                return;
            }
            const int *request = requests + route * ANNOUNCEMENT_WORDS;
            const int *saved = record + RP_SOURCES + unit * PAYMENT_SOURCE_WORDS;
            if (saved[PAY_SLOT] != request[ANN_SLOT] ||
                saved[PAY_INCARNATION] != request[ANN_INCARNATION] ||
                saved[PAY_ABILITY] != request[ANN_ABILITY] ||
                saved[PAY_MANA_CHOICE] != request[ANN_MANA_CHOICE]) {
                policy_fault(meta, 9002);
                return;
            }
            if (allowed[route]) {
                const int *production = facts + route * 5;
                for (int other = 0; other < domain[0]; ++other) {
                    if (requests[other * ANNOUNCEMENT_WORDS + ANN_SLOT] == request[ANN_SLOT]) {
                        allowed[other] = 0;
                    }
                }
                if (!policy_mana_add(
                        remaining, domain[4], production[0], production[1], production[2]) ||
                    !policy_mana_add(remaining, domain[4], 3, production[3], MR_NONE)) {
                    policy_fault(meta, 9008);
                    return;
                }
            }
        }
        int restriction = reservations[unit * MR_WORDS + MR_RESTRICTION];
        int lot = policy_payment_lot(remaining, domain[4], assignment[0], restriction);
        if (!policy_mana_take(remaining, domain[4], assignment[0], restriction, lot)) {
            policy_fault(meta, 9008);
            return;
        }
    }
    // One derived row per actual first-unit option. The other units in each row
    // are only a completion witness; the model selects them on later requests.
    int budget = max_nodes;
    for (int option = -2; option < POLICY_MANA_CHUNKS + domain[0] * 2; ++option) {
        bool decline = option == -2;
        if (decline && paid) {
            continue;
        }
        int route = option >= POLICY_MANA_CHUNKS ? (option - POLICY_MANA_CHUNKS) / 2 : -1;
        int bonus = route >= 0 ? (option - POLICY_MANA_CHUNKS) % 2 : 0;
        int provider = option >= 0 && option < POLICY_MANA_CHUNKS ? option : -1;
        if (!decline && paid == amount) {
            continue;
        }
        if (route >= 0 && !bf_accepted(outcomes, route)) {
            int error = outcomes[route * 3 + 1];
            if (error != ERR_COMMAND && error != ERR_STALE) {
                policy_fault(meta, 9008);
                return;
            }
            continue;
        }
        for (int color = 0; color < (decline ? 1 : 6); ++color) {
            bool selected_route = false;
            if (route >= 0) {
                const int *production = facts + route * 5;
                if (color != (bonus ? 3 : production[0])) {
                    continue;
                }
                for (int unit = 0; unit < paid; ++unit) {
                    selected_route |= record[RP_UNITS + unit * 4 + 1] == route;
                }
                if (!allowed[route] && !selected_route) {
                    continue;
                }
            }
            if (provider >= 0) {
                const int *chunk = chunks + provider * MK_WORDS;
                int producer = chunk[MK_SOURCE];
                if (chunk[MK_ACTIVE] && chunk[MK_OWNER] == record[4] &&
                    chunk[MK_PHYSICAL_KIND] == MPK_UNKNOWN &&
                    (producer <= 0 || producer >= slots ||
                        objects[((long long)game * slots + producer) * OBJECT_WORDS +
                                F_INCARNATION] != chunk[MK_INCARNATION])) {
                    policy_fault(meta, 9008);
                    return;
                }
            }
            int available = decline ? 1
                                    : policy_payment_available(record, chunks, reservations, facts,
                                          route, provider, color, bonus);
            if (available < 0) {
                policy_fault(meta, 9008);
                return;
            }
            if (!available) {
                continue;
            }
            if (count == POLICY_OFFERS) {
                policy_fault(meta, 9008);
                return;
            }
            int row = game * query_rows + count;
            int *witness = all_witnesses + (long long)row * ANNOUNCEMENT_WORDS;
            int *payments = all_payments + (long long)row * BF_UNITS * PAYMENT_SOURCE_WORDS;
            int *command = all_commands + (long long)row * COMMAND_WORDS;
            int *choice = all_choices + (game * POLICY_OFFERS + count) * 8;
            for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
                witness[word] = 0;
            }
            witness[ANN_KIND] = ANN_KIND_PAY_COST;
            witness[ANN_SLOT] = domain[5];
            witness[ANN_INCARNATION] = domain[6];
            command[0] = domain[9];
            command[1] = decline ? -1 : 0;
            command[2] = domain[4];
            command[3] = domain[8];
            command[4] = 0;
            all_players[row] = domain[4];
            choice[0] = decline ? PF_DECLINE : PF_PAY;
            choice[1] = route >= 0      ? requests[route * ANNOUNCEMENT_WORDS + ANN_SLOT]
                        : provider >= 0 ? -provider - 1
                                        : 0;
            // New inline-source grammar explicitly retains exact route/component.
            choice[2] = decline      ? 0
                        : route >= 0 ? (route + 1) * 16 + bonus * 8 + color + 1
                                     : color + 1;
            choice[3] = route;
            choice[4] = provider;
            choice[5] = color;
            choice[6] = bonus;
            choice[7] = available;
            if (!decline) {
                int view[33];
                for (int word = 0; word < 33; ++word) {
                    view[word] = remaining[word];
                }
                const int *production = route >= 0 ? facts + route * 5 : nullptr;
                if (route >= 0 && !selected_route) {
                    if (!policy_mana_add(
                            view, domain[4], production[0], production[1], production[2]) ||
                        !policy_mana_add(view, domain[4], 3, production[3], MR_NONE)) {
                        policy_fault(meta, 9008);
                        return;
                    }
                }
                int restriction = route >= 0 && !bonus ? production[2]
                                  : provider >= 0 ? chunks[provider * MK_WORDS + MK_RESTRICTION]
                                                  : MR_NONE;
                int lot = policy_payment_lot(view, domain[4], color, restriction);
                if (!policy_mana_take(view, domain[4], color, restriction, lot)) {
                    policy_fault(meta, 9008);
                    return;
                }
                int masks[BF_UNITS], result[3], units[BF_UNITS * 4], residual[BF_UNITS * 4];
                for (int unit = 0; unit < amount; ++unit) {
                    masks[unit] = 63;
                }
                bf_solve(masks, amount - paid - 1, requests, outcomes, facts, domain[0], view,
                    slots, budget, result, residual, nullptr, -1, allowed,
                    route >= 0 ? choice[1] : 0);
                budget -= result[1];
                if (result[0] < 0) {
                    policy_fault(meta, 9008);
                    return;
                }
                if (!result[0]) {
                    witness[ANN_KIND] = 0;
                    continue;
                }
                for (int word = 0; word < (amount - paid - 1) * 4; ++word) {
                    units[(paid + 1) * 4 + word] = residual[word];
                }
                for (int word = 0; word < paid * 4; ++word) {
                    units[word] = record[RP_UNITS + word];
                }
                units[paid * 4] = color;
                units[paid * 4 + 1] = route;
                units[paid * 4 + 2] = route >= 0 ? -1 : lot;
                units[paid * 4 + 3] = bonus;
                int *rms = all_rms + (long long)row * RESTRICTED_MANA_LOTS * RESTRICTED_SPEND_WORDS;
                int proposal[ANNOUNCEMENT_WORDS];
                for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
                    proposal[word] = witness[word];
                }
                if (!bf_payment_witness(proposal, units, amount, requests, facts, view, witness,
                        payments, rms, result)) {
                    policy_fault(meta, 9008);
                    return;
                }
                witness[ANN_PLAN_START] = count * BF_UNITS;
                witness[ANN_RESTRICTED_START] = count * RESTRICTED_MANA_LOTS;
            }
            ++count;
        }
    }
    // A zero-cost affirmative answer remains distinct from decline.
    if (!amount && count == 1) {
        int first = game * query_rows, second = first + 1;
        for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
            all_witnesses[(long long)second * ANNOUNCEMENT_WORDS + word] =
                all_witnesses[(long long)first * ANNOUNCEMENT_WORDS + word];
        }
        for (int word = 0; word < COMMAND_WORDS; ++word) {
            all_commands[second * COMMAND_WORDS + word] =
                all_commands[first * COMMAND_WORDS + word];
        }
        all_commands[second * COMMAND_WORDS + 1] = 0;
        all_players[second] = domain[4];
        int *choice = all_choices + (game * POLICY_OFFERS + 1) * 8;
        for (int word = 0; word < 8; ++word) {
            choice[word] = 0;
        }
        choice[0] = PF_CONFIRM;
        ++count;
    }
    all_counts[game] = count;
}

extern "C" __global__ void policy_resolution_payment_menu(const int *headers,
    const int *all_records, int *all_meta, int *all_offers, const int *choices, const int *counts,
    const int *outcomes, int games, int query_rows) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    const int *h = headers + game * HEADER_WORDS;
    int *meta = all_meta + game * PM_WORDS;
    if (meta[PM_ERROR] || !policy_payment_window(h) || h[H_COMMAND] != h[H_COMMAND_COUNT] ||
        h[H_PAYMENT_AMOUNT] < 0) {
        return;
    }
    int count = counts[game];
    if (!count) {
        policy_fault(meta, 9008);
        return;
    }
    for (int row = 0; row < count; ++row) {
        const int *outcome = outcomes + (game * query_rows + row) * 3;
        if (!outcome[0] || outcome[1]) {
            policy_fault(meta, 9008); // A refused completion witness is not an omitted choice.
            return;
        }
        for (int word = 0; word < 3; ++word) {
            all_offers[(game * POLICY_OFFERS + row) * 3 + word] =
                choices[(game * POLICY_OFFERS + row) * 8 + word];
        }
    }
    if (meta[PM_STATUS] != 1) {
        ++meta[PM_REQUEST];
        ++meta[PM_DECISION_ID];
    }
    meta[PM_STATUS] = 1;
    meta[PM_OFFER_COUNT] = count;
    meta[PM_ACTOR] = all_records[game * POLICY_RECORD_WORDS + 4];
    meta[PM_TURN] = h[H_TURN];
    meta[PM_STEP] = h[H_TURN_STEP];
    meta[PM_BOUNDARY_STEPS] = h[H_STEPS];
}

// Shared final input staging; actual native preflight remains authoritative.
__device__ bool policy_payment_queue(int *h, int *record, int *meta, const int *witness,
    const int *payments, const int *rms, const int *command, int *request,
    int announcement_capacity, int *native_payments, int payment_capacity, int *native_rms,
    int rms_capacity, int *native_command, bool decline) {
    int rows = decline ? 0 : witness[ANN_PLAN_COUNT] + witness[ANN_SACRIFICE_COUNT];
    int restricted = decline ? 0 : witness[ANN_RESTRICTED_COUNT];
    if (announcement_capacity < 1 || rows < 0 || rows > payment_capacity || rows > BF_UNITS ||
        restricted < 0 || restricted > RESTRICTED_MANA_LOTS || restricted > rms_capacity) {
        policy_fault(meta, 9008);
        return false;
    }
    for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
        request[word] = witness[word];
    }
    request[ANN_PLAN_START] = 0;
    request[ANN_SACRIFICE_START] = 0;
    request[ANN_RESTRICTED_START] = 0;
    for (int word = 0; word < restricted * RESTRICTED_SPEND_WORDS; ++word) {
        native_rms[word] = rms[word];
    }
    for (int word = 0; word < rows * PAYMENT_SOURCE_WORDS; ++word) {
        native_payments[word] = payments[word];
    }
    for (int word = 0; word < COMMAND_WORDS; ++word) {
        native_command[word] = command[word];
    }
    h[H_ANNOUNCEMENT_COUNT] = 1;
    h[H_COMMAND] = 0;
    h[H_COMMAND_COUNT] = 1;
    record[RP_PENDING] = !decline && record[3] >= 0;
    if (!record[RP_PENDING]) {
        record[RP_INITIALIZED] = 0;
    }
    meta[PM_KIND] = 0;
    return true;
}

extern "C" __global__ void policy_resolution_payment_select(int *headers, const int *objects,
    const int *stacks, int *all_records, int *all_meta, const int *handles, const bool *offered,
    const long long *selected, const bool *active, const int *all_choices, const int *counts,
    const int *outcomes, const int *witnesses, const int *payments, const int *rms,
    const int *commands, const int *source_requests, const int *source_facts, int source_capacity,
    int *controls, int *all_chunks, int *all_reservations, int *announcements,
    int announcement_capacity, int *native_payments, int payment_capacity, int *native_rms,
    int rms_capacity, int *native_commands, bool *ordinary_active, int games, int slots,
    int query_rows) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    int *meta = all_meta + game * PM_WORDS;
    bool owns = meta[PM_KIND] == POLICY_PAYMENT_KIND;
    ordinary_active[game] = active[game] && !owns;
    if (!active[game] || !owns || meta[PM_ERROR]) {
        return;
    }
    int *h = headers + game * HEADER_WORDS;
    int *record = all_records + game * POLICY_RECORD_WORDS;
    const int *stack = stacks + game * QUEUE * FRAME_WORDS;
    int *control = controls + game * MC_WORDS;
    long long index = selected[game];
    if (index < 0 || index >= counts[game] || meta[PM_STATUS] != 1 ||
        !offered[game * POLICY_OFFERS + index]) {
        policy_fault(meta, 9001);
        return;
    }
    const int *handle = handles + (game * POLICY_OFFERS + index) * 5;
    // Projection sorts candidates. Resolve the stable handle back to the
    // constructor row before reading its certificate and payment witness.
    int raw = -1;
    for (int candidate = 0; candidate < counts[game]; ++candidate) {
        const int *entry = all_choices + (game * POLICY_OFFERS + candidate) * 8;
        if (handle[2] == entry[0] && handle[3] == entry[1] && handle[4] == entry[2]) {
            if (raw >= 0) {
                policy_fault(meta, 9002);
                return;
            }
            raw = candidate;
        }
    }
    if (raw < 0) {
        policy_fault(meta, 9002);
        return;
    }
    const int *choice = all_choices + (game * POLICY_OFFERS + raw) * 8;
    if (handle[0] != meta[PM_REQUEST] || handle[1] != meta[PM_ACTOR] || handle[2] != choice[0] ||
        handle[3] != choice[1] || handle[4] != choice[2] || h[H_STEPS] != meta[PM_BOUNDARY_STEPS] ||
        h[H_TURN] != meta[PM_TURN] || h[H_TURN_STEP] != meta[PM_STEP] ||
        h[H_COMMAND] != h[H_COMMAND_COUNT] || !policy_payment_frame(h, stack, record) ||
        (record[3] >= 0 && (!control[MC_KNOWN] || control[MC_ERROR] ||
                               record[RP_GENERATION] != control[MC_LEDGER_GENERATION]))) {
        policy_fault(meta, 9002);
        return;
    }
    int option = record[3] < 0 ? choice[3] : raw;
    if (option < 0 || option >= query_rows) {
        policy_fault(meta, 9002);
        return;
    }
    int row = game * query_rows + option;
    if (!outcomes[row * 3] || outcomes[row * 3 + 1]) {
        policy_fault(meta, 9002);
        return;
    }
    if (record[3] < 0) {
        if (choice[0] == PF_SELECT) {
            int selected = record[RP_PAID];
            const int *actual =
                payments + ((long long)row * BF_UNITS + selected) * PAYMENT_SOURCE_WORDS;
            if (selected >= meta[PM_COUNT] || actual[PAY_SLOT] != handle[3] ||
                actual[PAY_INCARNATION] != handle[4]) {
                policy_fault(meta, 9002);
                return;
            }
            for (int word = 0; word < PAYMENT_SOURCE_WORDS; ++word) {
                record[RP_SOURCES + selected * PAYMENT_SOURCE_WORDS + word] = actual[word];
            }
            ++record[RP_PAID];
            ++meta[PM_CURSOR];
        } else if (choice[0] == PF_DECLINE || choice[0] == PF_CONFIRM || choice[0] == PF_DISCARD) {
            if (!policy_payment_queue(h, record, meta,
                    witnesses + (long long)row * ANNOUNCEMENT_WORDS,
                    payments + (long long)row * BF_UNITS * PAYMENT_SOURCE_WORDS,
                    rms + (long long)row * RESTRICTED_MANA_LOTS * RESTRICTED_SPEND_WORDS,
                    commands + row * COMMAND_WORDS,
                    announcements + (long long)game * announcement_capacity * ANNOUNCEMENT_WORDS,
                    announcement_capacity,
                    native_payments + (long long)game * payment_capacity * PAYMENT_SOURCE_WORDS,
                    payment_capacity,
                    native_rms + (long long)game * rms_capacity * RESTRICTED_SPEND_WORDS,
                    rms_capacity, native_commands + game * COMMANDS * COMMAND_WORDS,
                    choice[0] == PF_DECLINE)) {
                return;
            }
        } else {
            policy_fault(meta, 9001);
            return;
        }
        meta[PM_STATUS] = 0;
        meta[PM_OFFER_COUNT] = 0;
        ++meta[PM_SEMANTIC_DECISIONS];
        return;
    }
    if (choice[4] >= 0 && choice[0] == PF_PAY) {
        int provider = choice[4];
        if (provider >= POLICY_MANA_CHUNKS) {
            policy_fault(meta, 9002);
            return;
        }
        const int *chunk = all_chunks + (game * POLICY_MANA_CHUNKS + provider) * MK_WORDS;
        int chosen = 0;
        const int *prior_reservations = all_reservations + game * POLICY_COST_UNITS * MR_WORDS;
        for (int unit = 0; unit < record[RP_PAID]; ++unit) {
            const int *prior = prior_reservations + unit * MR_WORDS;
            chosen += prior[MR_KIND] == MANA_KIND_TRACKED && prior[MR_CHUNK] == provider;
        }
        if (!chunk[MK_ACTIVE] || chunk[MK_OWNER] != record[4] || chunk[MK_COLOR] != choice[5] ||
            chunk[MK_RESTRICTION] < 0 || chunk[MK_RESTRICTION] > 3 ||
            !record[10 + 3 + chunk[MK_RESTRICTION]] || chunk[MK_RESERVED] ||
            chunk[MK_AMOUNT] != choice[7] + chosen) {
            policy_fault(meta, 9002);
            return;
        }
    }
    int *reservations = all_reservations + game * POLICY_COST_UNITS * MR_WORDS;
    int paid = record[RP_PAID], route = choice[3], provider = choice[4];
    bool decline = choice[0] == PF_DECLINE;
    if (!decline && choice[0] != PF_CONFIRM) {
        int *unit = record + RP_UNITS + paid * 4;
        unit[0] = choice[5];
        unit[1] = route;
        int restriction =
            route >= 0 && !choice[6]
                ? source_facts[((long long)game * source_capacity + route) * 5 + 2]
            : provider >= 0
                ? all_chunks[(game * POLICY_MANA_CHUNKS + provider) * MK_WORDS + MK_RESTRICTION]
                : MR_NONE;
        unit[2] =
            route >= 0 ? -1 : policy_payment_lot(record + 10, record[4], choice[5], restriction);
        unit[3] = choice[6];
        int *reserved = reservations + paid * MR_WORDS;
        for (int word = 0; word < MR_WORDS; ++word) {
            reserved[word] = 0;
        }
        reserved[MR_KIND] = route >= 0      ? MANA_KIND_DIRECT
                            : provider >= 0 ? MANA_KIND_TRACKED
                                            : MANA_KIND_ORDINARY;
        reserved[MR_COLOR] = choice[5];
        reserved[MR_LOT] = unit[2];
        reserved[MR_RESTRICTION] = restriction;
        reserved[MR_CHUNK] = provider;
        reserved[MR_CHUNK_GENERATION] =
            provider >= 0
                ? all_chunks[(game * POLICY_MANA_CHUNKS + provider) * MK_WORDS + MK_GENERATION]
                : 0;
        if (route >= 0) {
            const int *source =
                source_requests + ((long long)game * source_capacity + route) * ANNOUNCEMENT_WORDS;
            int *saved = record + RP_SOURCES + paid * PAYMENT_SOURCE_WORDS;
            saved[PAY_SLOT] = source[ANN_SLOT];
            saved[PAY_INCARNATION] = source[ANN_INCARNATION];
            saved[PAY_ABILITY] = source[ANN_ABILITY];
            saved[PAY_MANA_CHOICE] = source[ANN_MANA_CHOICE];
            if (saved[PAY_SLOT] <= 0 || saved[PAY_SLOT] >= slots ||
                objects[((long long)game * slots + saved[PAY_SLOT]) * OBJECT_WORDS +
                        F_INCARNATION] != saved[PAY_INCARNATION]) {
                policy_fault(meta, 9002);
                return;
            }
        }
        ++record[RP_PAID];
        ++meta[PM_CURSOR];
    }
    if (decline || record[RP_PAID] == record[3]) {
        if (!policy_payment_queue(h, record, meta, witnesses + (long long)row * ANNOUNCEMENT_WORDS,
                payments + (long long)row * BF_UNITS * PAYMENT_SOURCE_WORDS,
                rms + (long long)row * RESTRICTED_MANA_LOTS * RESTRICTED_SPEND_WORDS,
                commands + row * COMMAND_WORDS,
                announcements + (long long)game * announcement_capacity * ANNOUNCEMENT_WORDS,
                announcement_capacity,
                native_payments + (long long)game * payment_capacity * PAYMENT_SOURCE_WORDS,
                payment_capacity,
                native_rms + (long long)game * rms_capacity * RESTRICTED_SPEND_WORDS, rms_capacity,
                native_commands + game * COMMANDS * COMMAND_WORDS, decline)) {
            return;
        }
    }
    meta[PM_STATUS] = 0;
    meta[PM_OFFER_COUNT] = 0;
    ++meta[PM_SEMANTIC_DECISIONS];
}

// Consume the append-only observer without modifying its raw records. Existing
// tracked sources are debited by the model's exact chosen producer; each new
// source keeps its actual pre-cost physical provenance for any unspent output.
extern "C" __global__ void policy_resolution_payment_observe(const int *headers, int *all_records,
    const int *arena, int *controls, int *all_chunks, int *all_reservations, const bool *active,
    bool *ordinary_active, int games, int capacity) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    int *record = all_records + game * POLICY_RECORD_WORDS;
    bool owns = record[RP_INITIALIZED] == 1380995377 && record[RP_PENDING] == 1;
    ordinary_active[game] = active[game] && !owns;
    if (!active[game] || !owns) {
        return;
    }
    const int *h = headers + game * HEADER_WORDS;
    int *control = controls + game * MC_WORDS;
    int *chunks = all_chunks + game * POLICY_MANA_CHUNKS * MK_WORDS;
    int *reservations = all_reservations + game * POLICY_COST_UNITS * MR_WORDS;
    const int *observations = arena + game * (3 + capacity * MANA_OBSERVATION_WORDS);
    if (h[H_ERROR] || observations[1] || observations[0] < 0 || observations[0] > capacity ||
        observations[2] != control[MC_LEDGER_GENERATION]) {
        policy_mana_data_error(control, MANA_ERROR_EVENT);
        return;
    }
    // A bounded advance may not have consumed its queued actual command yet.
    if (h[H_COMMAND] != h[H_COMMAND_COUNT] && !observations[0]) {
        return;
    }
    int spent[6][4] = {}, expected[6][4] = {};
    for (int unit = 0; unit < record[RP_PAID]; ++unit) {
        const int *reserved = reservations + unit * MR_WORDS;
        int color = reserved[MR_COLOR], restriction = reserved[MR_RESTRICTION];
        if (color < 0 || color >= 6 || restriction < 0 || restriction > 3) {
            policy_mana_data_error(control, MANA_ERROR_EVENT);
            return;
        }
        ++expected[color][restriction];
    }
    for (int index = 0; index < observations[0]; ++index) {
        const int *event = observations + 3 + index * MANA_OBSERVATION_WORDS;
        if (event[MO_KIND] == MO_KIND_SPEND) {
            int color = event[MO_COLOR];
            if (event[MO_PLAYER] != record[4] || event[MO_SOURCE] != record[5] ||
                event[MO_INCARNATION] != record[6] || event[MO_FRAME_INSTANCE] != record[7] ||
                color < 0 || color >= 6 || event[MO_RESTRICTION] < 0 || event[MO_RESTRICTION] > 3 ||
                event[MO_AMOUNT] <= 0) {
                policy_mana_data_error(control, MANA_ERROR_EVENT);
                return;
            }
            spent[color][event[MO_RESTRICTION]] += event[MO_AMOUNT];
        } else if (event[MO_KIND] != MO_KIND_ADD) {
            policy_mana_data_error(control, MANA_ERROR_EVENT);
            return;
        }
    }
    for (int color = 0; color < 6; ++color) {
        for (int restriction = 0; restriction < 4; ++restriction) {
            if (spent[color][restriction] != expected[color][restriction]) {
                policy_mana_data_error(control, MANA_ERROR_EVENT);
                return;
            }
        }
    }
    for (int unit = 0; unit < record[RP_PAID]; ++unit) {
        const int *reserved = reservations + unit * MR_WORDS;
        if (reserved[MR_KIND] != MANA_KIND_TRACKED) {
            continue;
        }
        int provider = reserved[MR_CHUNK];
        if (provider < 0 || provider >= POLICY_MANA_CHUNKS) {
            policy_mana_data_error(control, MANA_ERROR_EVENT);
            return;
        }
        int *chunk = chunks + provider * MK_WORDS;
        if (!chunk[MK_ACTIVE] || chunk[MK_GENERATION] != reserved[MR_CHUNK_GENERATION] ||
            chunk[MK_OWNER] != record[4] || chunk[MK_COLOR] != reserved[MR_COLOR] ||
            chunk[MK_RESTRICTION] != reserved[MR_RESTRICTION] || chunk[MK_AMOUNT] <= 0 ||
            chunk[MK_RESERVED]) {
            policy_mana_data_error(control, MANA_ERROR_EVENT);
            return;
        }
        --chunk[MK_AMOUNT];
        chunk[MK_ACTIVE] = chunk[MK_AMOUNT] > 0;
    }
    for (int index = 0; index < observations[0]; ++index) {
        const int *event = observations + 3 + index * MANA_OBSERVATION_WORDS;
        if (event[MO_KIND] != MO_KIND_ADD) {
            continue;
        }
        if (event[MO_REASON] == MO_REASON_EFFECT) {
            policy_mana_chunk(control, chunks, event, true, event[MO_ABILITY], MANA_ROLE_FLOAT);
            continue;
        }
        if (event[MO_REASON] == MO_REASON_BONUS && !event[MO_RESTRICTION]) {
            continue; // Independent bonus red remains untracked ordinary mana.
        }
        if (event[MO_REASON] != MO_REASON_BASE || event[MO_PLAYER] != record[4] ||
            event[MO_AMOUNT] <= 0 || event[MO_PHYSICAL_KIND] < MPK_UNKNOWN ||
            event[MO_PHYSICAL_KIND] > MPK_COPY ||
            (event[MO_PHYSICAL_KIND] == MPK_REAL_CARD && event[MO_PRINTED_DEFINITION] <= 0)) {
            policy_mana_data_error(control, MANA_ERROR_EVENT);
            return;
        }
        int used = 0;
        bool selected = false;
        for (int unit = 0; unit < record[RP_PAID]; ++unit) {
            const int *source = record + RP_SOURCES + unit * PAYMENT_SOURCE_WORDS;
            if (record[RP_UNITS + unit * 4 + 1] >= 0 && source[PAY_SLOT] == event[MO_SOURCE] &&
                source[PAY_INCARNATION] == event[MO_INCARNATION] &&
                source[PAY_ABILITY] == event[MO_ABILITY]) {
                selected = true;
                used += record[RP_UNITS + unit * 4 + 3] == 0;
            }
        }
        if (!selected || used > event[MO_AMOUNT]) {
            policy_mana_data_error(control, MANA_ERROR_EVENT);
            return;
        }
        if (used < event[MO_AMOUNT]) {
            int retained[MANA_OBSERVATION_WORDS];
            for (int word = 0; word < MANA_OBSERVATION_WORDS; ++word) {
                retained[word] = event[word];
            }
            retained[MO_AMOUNT] -= used;
            policy_mana_chunk(control, chunks, retained, false, event[MO_ABILITY], MANA_ROLE_FLOAT);
        }
    }
    for (int word = 0; word < POLICY_COST_UNITS * MR_WORDS; ++word) {
        reservations[word] = 0;
    }
    record[RP_PENDING] = record[RP_INITIALIZED] = 0;
    control[MC_LAST_TURN] = h[H_TURN];
    control[MC_LAST_STEP] = h[H_TURN_STEP];
    control[MC_EVENT_STEPS] = h[H_STEPS];
    control[MC_EVENT_COUNT] = control[MC_EVENT_CURSOR] = observations[0];
    policy_mana_bump(control);
}
