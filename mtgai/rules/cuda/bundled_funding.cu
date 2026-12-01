// One rule-neutral assignment transport for ordinary, convoke and typed
// resolution consumers. The actual native consumer still certifies each plan.
// objects is the caller's current per-game view, required only for convoke rows.
__device__ bool bf_payment_witness(const int *proposal, const int *unit_rows, int count,
    const int *requests, const int *facts, const int *context, int *witness, int *payments,
    int *restricted, int *result, const int *objects = nullptr, int slots = 0) {
    if (count < 0 || count > BF_UNITS) {
        result[0] = BF_INCOMPLETE;
        result[2] = BF_BAD_INPUT;
        witness[ANN_KIND] = 0;
        return false;
    }
    for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
        witness[word] = proposal[word];
    }
    witness[ANN_PLAN_START] = 0;
    witness[ANN_CONVOKE_START] = 0;
    witness[ANN_CONVOKE_COUNT] = 0;
    witness[ANN_RESTRICTED_START] = 0;
    int used = 0, allocations = 0;
    for (int unit = 0; unit < count; ++unit) {
        const int *assignment = unit_rows + unit * BF_UNIT_WORDS;
        int color = assignment[0], route = assignment[1], lot = assignment[2];
        if (route == -2) {
            continue;
        }
        ++witness[ANN_WHITE + color];
        int restriction = lot >= 0                       ? context[13 + lot * 5 + 2]
                          : route >= 0 && !assignment[3] ? facts[route * 5 + 2]
                                                         : MR_NONE;
        if (restriction) {
            int selected = 0;
            for (; selected < allocations; ++selected) {
                const int *prior = restricted + selected * RESTRICTED_SPEND_WORDS;
                if (prior[RMS_COLOR] == color && prior[RMS_RESTRICTION] == restriction) {
                    break;
                }
            }
            if (selected == allocations) {
                if (allocations == RESTRICTED_MANA_LOTS) {
                    result[0] = BF_INCOMPLETE;
                    result[2] = BF_RMS_CAPACITY;
                    witness[ANN_KIND] = 0;
                    return false;
                }
                ++allocations;
                int *allocation = restricted + selected * RESTRICTED_SPEND_WORDS;
                allocation[RMS_COLOR] = color;
                allocation[RMS_RESTRICTION] = restriction;
                allocation[RMS_AMOUNT] = 0;
            }
            ++restricted[selected * RESTRICTED_SPEND_WORDS + RMS_AMOUNT];
        }
        if (route < 0) {
            continue;
        }
        const int *source = requests + route * ANNOUNCEMENT_WORDS;
        bool seen = false;
        for (int previous = 0; previous < unit; ++previous) {
            int old_route = unit_rows[previous * BF_UNIT_WORDS + 1];
            if (old_route >= 0 &&
                requests[old_route * ANNOUNCEMENT_WORDS + ANN_SLOT] == source[ANN_SLOT]) {
                if (old_route != route) {
                    result[0] = BF_INCOMPLETE;
                    result[2] = BF_BAD_INPUT;
                    witness[ANN_KIND] = 0;
                    return false;
                }
                seen = true;
            }
        }
        if (!seen) {
            int *payment = payments + (used++) * PAYMENT_SOURCE_WORDS;
            payment[PAY_SLOT] = source[ANN_SLOT];
            payment[PAY_INCARNATION] = source[ANN_INCARNATION];
            payment[PAY_ABILITY] = source[ANN_ABILITY];
            payment[PAY_MANA_CHOICE] = source[ANN_MANA_CHOICE];
        }
    }
    witness[ANN_PLAN_COUNT] = used;
    for (int unit = 0; unit < count; ++unit) {
        const int *assignment = unit_rows + unit * BF_UNIT_WORDS;
        if (assignment[1] != -2) {
            continue;
        }
        if (!witness[ANN_CONVOKE_COUNT]) {
            witness[ANN_CONVOKE_START] = witness[ANN_PLAN_START] + used;
        }
        int slot = assignment[2];
        if (!objects || slot <= 0 || slot >= slots || used >= BF_UNITS ||
            objects[slot * OBJECT_WORDS + F_INCARNATION] <= 0 ||
            (assignment[0] != 6 && (assignment[0] < 0 || assignment[0] >= 5))) {
            result[0] = BF_INCOMPLETE;
            result[2] = BF_BAD_INPUT;
            witness[ANN_KIND] = 0;
            return false;
        }
        int *payment = payments + (used++) * PAYMENT_SOURCE_WORDS;
        payment[PAY_SLOT] = slot;
        payment[PAY_INCARNATION] = objects[slot * OBJECT_WORDS + F_INCARNATION];
        payment[PAY_ABILITY] = 0;
        payment[PAY_MANA_CHOICE] = assignment[0] == 6 ? -1 : assignment[0];
        ++witness[ANN_CONVOKE_COUNT];
    }
    witness[ANN_RESTRICTED_COUNT] = allocations;
    return true;
}

// Standalone derived funding service; ordinary native preflight certifies it.
extern "C" __global__ void rules_fund_bundles(const int *proposals, const int *cost_outcomes,
    const int *invoices, const int *context_outcomes, const int *contexts,
    const int *source_requests, const int *source_outcomes, const int *source_facts,
    const int *source_summary, int *witnesses, int *payments, int *restricted, int *math,
    int *units, int games, int proposal_count, int source_capacity, int slots, int max_nodes,
    const signed char *compatibilities = nullptr, const int *excluded_routes = nullptr,
    int use_compatibility = 0, int use_exclusions = 0, const int *convoke_masks = nullptr,
    const int *convoke_outcomes = nullptr, const int *objects = nullptr, int use_convoke = 0) {
    int row = blockIdx.x * blockDim.x + threadIdx.x;
    if (row >= games * proposal_count) {
        return;
    }
    int game = row / proposal_count;
    int *result = math + row * 3;
    result[0] = BF_INCOMPLETE;
    result[1] = 0;
    result[2] = BF_ADMISSION; // Native cost/context admission unavailable.
    int *witness = witnesses + row * ANNOUNCEMENT_WORDS;
    for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
        witness[word] = 0;
    }
    int *unit_rows = units + row * BF_UNITS * BF_UNIT_WORDS;
    for (int word = 0; word < BF_UNITS * BF_UNIT_WORDS; ++word) {
        unit_rows[word] = -1;
    }
    if (!cost_outcomes[row * 3] || !context_outcomes[row * 3]) {
        return;
    }
    int route_count = source_summary[game * 3];
    if (source_summary[game * 3 + 1] || route_count < 0 || route_count > source_capacity) {
        result[2] = BF_RESOURCE_VIEW; // Resource view incomplete, never a negative funding proof.
        return;
    }
    const int *proposal = proposals + row * ANNOUNCEMENT_WORDS;
    if ((proposal[ANN_KIND] != ANN_KIND_CAST && proposal[ANN_KIND] != ANN_KIND_ACTIVATE) ||
        proposal[ANN_PLAN_START] || proposal[ANN_PLAN_COUNT] || proposal[ANN_RESTRICTED_START] ||
        proposal[ANN_RESTRICTED_COUNT] || proposal[ANN_CONVOKE_START] ||
        proposal[ANN_CONVOKE_COUNT]) {
        result[2] = BF_BAD_INPUT;
        return;
    }
    for (int color = 0; color < MANA_TYPE_COUNT; ++color) {
        if (proposal[ANN_WHITE + color]) {
            result[2] = BF_BAD_INPUT;
            return;
        }
    }
    bool convoke = use_convoke && proposal[ANN_KIND] == ANN_KIND_CAST;
    if (convoke && !bf_accepted(convoke_outcomes, row)) {
        result[2] = BF_PAYABLE_VIEW;
        return;
    }
    const int *convokers = convoke ? convoke_masks + (long long)row * slots : nullptr;
    int masks[BF_UNITS];
    int count = policy_invoice_masks(invoices + row * 9, masks);
    const int *requests = source_requests + (long long)game * source_capacity * ANNOUNCEMENT_WORDS;
    const int *facts = source_facts + (long long)game * source_capacity * 5;
    const int *outcomes = source_outcomes + (long long)game * source_capacity * 3;
    const int *context = contexts + row * 33;
    if (count < 0 && convoke) {
        bool substitutions = false;
        for (int slot = 1; slot < slots; ++slot) {
            substitutions |= convokers[slot] != 0;
        }
        if (substitutions) {
            result[2] = BF_PAYABLE_VIEW;
            return;
        }
    }
    if (count < 0) {
        // A strict capacity upper bound can reject an oversized X probe without
        // materializing more than31 original unit identities. Count a maximum
        // useful bundle per physical source, never sum color/profile alternatives.
        const int *invoice = invoices + row * 9;
        long long demand = (long long)invoice[0] + invoice[8], available = 0, group_max = 0;
        bool known = invoice[0] >= 0 && invoice[8] >= 0 && !(invoice[7] & ~63) &&
                     (!invoice[8] || invoice[7]);
        int checked[3], unused[BF_UNITS * BF_UNIT_WORDS], no_masks[1];
        bf_solve(no_masks, 0, requests, outcomes, facts, route_count, context, slots, max_nodes,
            checked, unused);
        known &= checked[0] == BF_CANDIDATE;
        if (!known) {
            return;
        }
        for (int color = 0; color < MANA_TYPE_COUNT; ++color) {
            known &= invoice[1 + color] >= 0;
            demand += invoice[1 + color];
            available += context[7 + color];
        }
        for (int lot = 0; lot < RESTRICTED_MANA_LOTS; ++lot) {
            available += context[13 + lot * 5 + 4];
        }
        int previous = -1;
        for (int route = 0; route < route_count; ++route) {
            int slot = requests[route * ANNOUNCEMENT_WORDS + ANN_SLOT];
            if (slot != previous) {
                available += group_max;
                group_max = 0;
                previous = slot;
            }
            if (!bf_accepted(outcomes, route)) {
                int error = outcomes[route * 3 + 1];
                known &= error == ERR_COMMAND || error == ERR_STALE;
                continue;
            }
            long long amount = bf_base(facts, context, route) + (long long)facts[route * 5 + 3];
            group_max = amount > group_max ? amount : group_max;
        }
        available += group_max;
        if (known && demand > available) {
            result[0] = BF_NO_MATCH;
            result[2] = BF_OK;
        }
        return;
    }
    if (convoke) {
        for (int unit = 0; unit < invoices[row * 9]; ++unit) {
            masks[unit] |= 64;
        }
    }
    bf_solve(masks, count, requests, outcomes, facts, route_count, context, slots, max_nodes,
        result, unit_rows, nullptr, use_exclusions ? excluded_routes[row] : -1,
        use_compatibility && (proposal[ANN_KIND] == ANN_KIND_ACTIVATE ||
                                 (proposal[ANN_KIND] == ANN_KIND_CAST &&
                                     (proposal[ANN_BEHOLD_SLOT] || proposal[ANN_SACRIFICE_SLOT] ||
                                         proposal[ANN_DISCARD_SLOT])))
            ? compatibilities + (long long)row * source_capacity
            : nullptr,
        0, convokers);

    // Native invoice capture already applies the actual any-type payable
    // permission. NO_MATCH is exact for this supplied invoice/resource grammar,
    // independent of source zone; unknown native facts remain INCOMPLETE above.
    if (result[0] != BF_CANDIDATE) {
        return;
    }
    if (!bf_payment_witness(proposal, unit_rows, count, requests, facts, context, witness,
            payments + (long long)row * BF_UNITS * PAYMENT_SOURCE_WORDS,
            restricted + (long long)row * RESTRICTED_MANA_LOTS * RESTRICTED_SPEND_WORDS, result,
            objects ? objects + (long long)game * slots * OBJECT_WORDS : nullptr, slots)) {
        return;
    }
    int payment_start = (row % proposal_count) * BF_UNITS;
    witness[ANN_PLAN_START] += payment_start;
    witness[ANN_RESTRICTED_START] += (row % proposal_count) * RESTRICTED_MANA_LOTS;
    if (witness[ANN_CONVOKE_COUNT]) {
        witness[ANN_CONVOKE_START] += payment_start;
    }
}

extern "C" __global__ void rules_certify_bundle_funding(
    const int *math, const int *native_outcomes, int *results, int rows) {
    int row = blockIdx.x * blockDim.x + threadIdx.x;
    if (row >= rows) {
        return;
    }
    results[row * 3] = math[row * 3];
    results[row * 3 + 1] = math[row * 3 + 1];
    results[row * 3 + 2] = math[row * 3 + 2];
    if (math[row * 3] == BF_CANDIDATE &&
        (!native_outcomes[row * 3] || native_outcomes[row * 3 + 1])) {
        results[row * 3] = BF_INCOMPLETE;
        results[row * 3 + 2] =
            BF_NATIVE_REFUSAL; // One resource candidate's native refusal is not NO_MATCH.
    }
}
