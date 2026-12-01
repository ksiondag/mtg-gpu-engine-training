// Same record/frame lease as generic resolution payments; no mana ledger change.
extern "C" __global__ void policy_resolution_nonmana_prepare(const int *headers, const int *stacks,
    const int *domains, int *all_records, int *all_meta, int *all_prefix, int games) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    int *prefix = all_prefix + game * 8;
    for (int word = 0; word < 8; ++word) {
        prefix[word] = 0;
    }
    const int *h = headers + game * HEADER_WORDS;
    int *meta = all_meta + game * PM_WORDS;
    if (h[H_MODE] != M_UNLESS_PAYMENT || h[H_PAYMENT_AMOUNT] >= 0 || meta[PM_ERROR] ||
        h[H_COMMAND] != h[H_COMMAND_COUNT]) {
        return;
    }
    int *record = all_records + game * POLICY_RECORD_WORDS;
    const int *domain = domains + game * RP_DOMAIN_WORDS;
    const int *stack = stacks + game * QUEUE * FRAME_WORDS;
    if (domain[3] == (-2147483647 - 1)) {
        policy_fault(meta, 9008);
        return;
    }
    int required = domain[3] == -1 ? 1 : -domain[3] - UNLESS_COST_SACRIFICE_OFFSET;
    if (domain[1] || required < 1 || required > 3) {
        policy_fault(meta, 9008);
        return;
    }
    if (meta[PM_KIND] != POLICY_PAYMENT_KIND) {
        for (int word = 0; word < RP_DOMAIN_WORDS; ++word) {
            record[word] = domain[word];
        }
        record[RP_PAID] = record[RP_PENDING] = 0;
        record[RP_INITIALIZED] = 1380995377;
        int related = policy_payment_related(h, stack);
        for (int word = 0; word < FRAME_WORDS; ++word) {
            record[RP_FRAME + word] = stack[(h[H_STACK_COUNT] - 1) * FRAME_WORDS + word];
            record[RP_RELATED + word] = related < 0 ? 0 : stack[related * FRAME_WORDS + word];
        }
        meta[PM_KIND] = POLICY_PAYMENT_KIND;
        meta[PM_MODE] = domain[3] == -1 ? PMODE_WARD_DISCARD : PMODE_WARD_SACRIFICE;
        meta[PM_CURSOR] = 0;
        meta[PM_COUNT] = required;
    } else if (!policy_payment_frame(h, stack, record)) {
        policy_fault(meta, 9002);
        return;
    }
    int selected = record[RP_PAID];
    if (selected < 0 || selected > required || (domain[3] == -1 && selected)) {
        policy_fault(meta, 9002);
        return;
    }
    prefix[0] = selected;
    for (int index = 0; index < selected; ++index) {
        prefix[1 + 2 * index] = record[RP_SOURCES + index * PAYMENT_SOURCE_WORDS + PAY_SLOT];
        prefix[2 + 2 * index] = record[RP_SOURCES + index * PAYMENT_SOURCE_WORDS + PAY_INCARNATION];
    }
    prefix[7] = 1;
}

extern "C" __global__ void policy_resolution_nonmana_menu(const int *headers, const int *objects,
    const int *all_records, int *all_meta, int *offers, int *choices, int *counts,
    const int *outcomes, int games, int slots, int query_rows) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    const int *h = headers + game * HEADER_WORDS;
    int *meta = all_meta + game * PM_WORDS;
    if (h[H_MODE] != M_UNLESS_PAYMENT || h[H_PAYMENT_AMOUNT] >= 0 || meta[PM_ERROR] ||
        h[H_COMMAND] != h[H_COMMAND_COUNT]) {
        return;
    }
    const int *record = all_records + game * POLICY_RECORD_WORDS;
    if (query_rows < slots + 1) {
        policy_fault(meta, 9008);
        return;
    }
    const int *native = outcomes + game * query_rows * 3;
    if (!native[0] || native[1]) {
        policy_fault(meta, 9002);
        return;
    }
    int count = 0;
    for (int option = 0; option < slots + 1; ++option) {
        const int *outcome = native + option * 3;
        if (!outcome[0]) {
            int error = outcome[1];
            if (error && error != ERR_COMMAND && error != ERR_STALE) {
                policy_fault(meta, 9008);
                return;
            }
            continue;
        }
        if (count >= POLICY_OFFERS) {
            policy_fault(meta, 9008);
            return;
        }
        int *choice = choices + (game * POLICY_OFFERS + count) * 8;
        for (int word = 0; word < 8; ++word) {
            choice[word] = 0;
        }
        int family = option == 0       ? PF_DECLINE
                     : option == 1     ? PF_CONFIRM
                     : record[3] == -1 ? PF_DISCARD
                                       : PF_SELECT;
        int slot = option < 2 ? 0 : option - 1;
        choice[0] = family;
        choice[1] = slot;
        choice[2] = family == PF_SELECT
                        ? objects[((long long)game * slots + slot) * OBJECT_WORDS + F_INCARNATION]
                        : 0;
        choice[3] = option;
        choice[4] = -1;
        for (int word = 0; word < 3; ++word) {
            offers[(game * POLICY_OFFERS + count) * 3 + word] = choice[word];
        }
        ++count;
    }
    counts[game] = count;
    if (meta[PM_STATUS] != 1) {
        ++meta[PM_REQUEST];
        ++meta[PM_DECISION_ID];
    }
    meta[PM_STATUS] = 1;
    meta[PM_OFFER_COUNT] = count;
    meta[PM_ACTOR] = record[4];
    meta[PM_TURN] = h[H_TURN];
    meta[PM_STEP] = h[H_TURN_STEP];
    meta[PM_BOUNDARY_STEPS] = h[H_STEPS];
}

extern "C" __global__ void policy_resolution_nonmana_guard(
    const int *headers, const int *outcomes, const bool *active, int *all_meta, int games) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games || !active[game]) {
        return;
    }
    const int *h = headers + game * HEADER_WORDS;
    if (h[H_MODE] == M_UNLESS_PAYMENT && h[H_PAYMENT_AMOUNT] < 0 &&
        (!outcomes[game * 3] || outcomes[game * 3 + 1])) {
        policy_fault(all_meta + game * PM_WORDS, 9002);
    }
}
