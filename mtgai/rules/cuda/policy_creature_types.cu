// Quotient representatives cover every native canonical type. If there are
// more than256, bank selection is a policy-only stage, never a rule mutation.
static_assert(PTR_WORDS <= POLICY_RECORD_WORDS, "Creature-type lease fits existing records");

__device__ bool policy_type_identity(
    const int *h, const int *stack, const int *domain, const int *record) {
    if (h[H_MODE] != M_OBJECT_CHOICE || h[H_CHOICE_KIND] != CHOICE_KIND_CREATURE_TYPE ||
        h[H_STACK_COUNT] <= 0 || h[H_STACK_COUNT] > QUEUE ||
        h[H_CHOICE_REQUEST] != record[PT_REQUEST] || h[H_CHOICE_FRAME] != record[PT_FRAME] ||
        h[H_CHOICE_PLAYER] != record[PT_PLAYER] || h[H_PC] != record[PT_PC] ||
        h[H_CHOICE_ANSWER] != -1 || domain[TYPE_QUERY_ERROR] ||
        domain[TYPE_QUERY_KIND] != CHOICE_KIND_CREATURE_TYPE ||
        domain[TYPE_QUERY_COUNT] != record[PT_COUNT] ||
        domain[TYPE_QUERY_QUOTIENT] != record[PT_QUOTIENT]) {
        return false;
    }
    int stage = record[PT_STAGE], count = record[PT_COUNT], bank = record[PT_BANK];
    if (stage < 0 || stage > 2 || count <= 0 || count > CREATURE_TYPE_ID_COUNT ||
        (stage == 0 ? count > POLICY_OFFERS : count <= POLICY_OFFERS) ||
        (stage == 2 && (bank < 0 || bank >= (count + POLICY_OFFERS - 1) / POLICY_OFFERS))) {
        return false;
    }
    const int *frame = stack + (h[H_STACK_COUNT] - 1) * FRAME_WORDS;
    for (int word = 0; word < FRAME_WORDS; ++word) {
        if (frame[word] != record[PTR_FRAME + word]) {
            return false;
        }
    }
    for (int index = 0; index < CREATURE_TYPE_ID_COUNT; ++index) {
        if (domain[TYPE_QUERY_REPRESENTATIVES + index] != record[PTR_REPRESENTATIVES + index]) {
            return false;
        }
    }
    return true;
}

__device__ int policy_type_offers(const int *domain, int stage, int bank, int *offers) {
    int count = domain[TYPE_QUERY_COUNT];
    if (stage == 1) {
        int banks = (count + POLICY_OFFERS - 1) / POLICY_OFFERS;
        for (int index = 0; index < banks; ++index) {
            offers[index * 3] = PF_MODE;
            offers[index * 3 + 1] = 0;
            offers[index * 3 + 2] = index;
        }
        return banks;
    }
    int begin = stage == 2 ? bank * POLICY_OFFERS : 0;
    int end = min(count, begin + POLICY_OFFERS);
    for (int index = begin; index < end; ++index) {
        offers[(index - begin) * 3] = PF_SELECT;
        offers[(index - begin) * 3 + 1] = domain[TYPE_QUERY_REPRESENTATIVES + index];
        offers[(index - begin) * 3 + 2] = 0;
    }
    return end - begin;
}

extern "C" __global__ void policy_creature_type_menu(const int *headers, const int *all_stack,
    const int *all_domain, int *all_meta, int *all_records, int *all_offers, int games, int slots) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    const int *h = headers + game * HEADER_WORDS;
    int *meta = all_meta + game * PM_WORDS;
    if (h[H_MODE] != M_OBJECT_CHOICE || h[H_CHOICE_KIND] != CHOICE_KIND_CREATURE_TYPE ||
        h[H_COMMAND] != h[H_COMMAND_COUNT] || meta[PM_ERROR]) {
        return;
    }
    const int *stack = all_stack + game * QUEUE * FRAME_WORDS;
    const int *domain = all_domain + (long long)game * TYPE_QUERY_WORDS;
    int *record = all_records + game * POLICY_RECORD_WORDS;
    if (meta[PM_MODE] == PMODE_CHOOSE_TYPE && meta[PM_STATUS] == 1 &&
        meta[PM_BOUNDARY_STEPS] == h[H_STEPS]) {
        if (!policy_type_identity(h, stack, domain, record)) {
            policy_fault(meta, 9002);
        }
        return;
    }
    if (h[H_STACK_COUNT] <= 0 || h[H_STACK_COUNT] > QUEUE || domain[TYPE_QUERY_ERROR] ||
        domain[TYPE_QUERY_KIND] != CHOICE_KIND_CREATURE_TYPE || domain[TYPE_QUERY_COUNT] <= 0 ||
        domain[TYPE_QUERY_COUNT] > CREATURE_TYPE_ID_COUNT) {
        policy_fault(meta, 9002);
        return;
    }
    const int *frame = stack + (h[H_STACK_COUNT] - 1) * FRAME_WORDS;
    record[PT_REQUEST] = h[H_CHOICE_REQUEST];
    record[PT_FRAME] = h[H_CHOICE_FRAME];
    record[PT_PLAYER] = h[H_CHOICE_PLAYER];
    record[PT_PC] = h[H_PC];
    record[PT_QUOTIENT] = domain[TYPE_QUERY_QUOTIENT];
    record[PT_COUNT] = domain[TYPE_QUERY_COUNT];
    record[PT_STAGE] = domain[TYPE_QUERY_COUNT] > POLICY_OFFERS ? 1 : 0;
    record[PT_BANK] = 0;
    for (int word = 0; word < FRAME_WORDS; ++word) {
        record[PTR_FRAME + word] = frame[word];
    }
    for (int index = 0; index < CREATURE_TYPE_ID_COUNT; ++index) {
        record[PTR_REPRESENTATIVES + index] = domain[TYPE_QUERY_REPRESENTATIVES + index];
    }
    meta[PM_OFFER_COUNT] =
        policy_type_offers(domain, record[PT_STAGE], 0, all_offers + game * POLICY_OFFERS * 3);
    meta[PM_MODE] = PMODE_CHOOSE_TYPE;
    meta[PM_ACTOR] = h[H_CHOICE_PLAYER];
    meta[PM_CURSOR] = frame[FR_SOURCE];
    meta[PM_KIND] = meta[PM_COUNT] = 0;
    meta[PM_STATUS] = 1;
    meta[PM_TURN] = h[H_TURN];
    meta[PM_STEP] = h[H_TURN_STEP];
    meta[PM_BOUNDARY_STEPS] = h[H_STEPS];
    ++meta[PM_REQUEST];
    ++meta[PM_DECISION_ID];
}

__device__ void policy_creature_type_select(int *h, const int *stack, const int *domain, int *meta,
    int *record, const int *handle, int *command, int *offers) {
    if (!policy_type_identity(h, stack, domain, record)) {
        policy_fault(meta, 9002);
        return;
    }
    if (record[PT_STAGE] == 1) {
        int bank = handle[4];
        if (handle[2] != PF_MODE || handle[3] || bank < 0 ||
            bank * POLICY_OFFERS >= domain[TYPE_QUERY_COUNT]) {
            policy_fault(meta, 9002);
            return;
        }
        record[PT_STAGE] = 2;
        record[PT_BANK] = bank;
        meta[PM_OFFER_COUNT] = policy_type_offers(domain, 2, bank, offers);
        ++meta[PM_REQUEST];
        ++meta[PM_DECISION_ID];
        ++meta[PM_SEMANTIC_DECISIONS];
        ++meta[PM_COMPONENTS];
        return;
    }
    int begin = record[PT_STAGE] == 2 ? record[PT_BANK] * POLICY_OFFERS : 0;
    int end = min(domain[TYPE_QUERY_COUNT], begin + POLICY_OFFERS);
    bool member = false;
    for (int index = begin; index < end; ++index) {
        member |= domain[TYPE_QUERY_REPRESENTATIVES + index] == handle[3];
    }
    if (handle[2] != PF_SELECT || handle[4] || !member) {
        policy_fault(meta, 9002);
        return;
    }
    for (int word = 0; word < COMMAND_WORDS; ++word) {
        command[word] = 0;
    }
    command[0] = CMD_CHOOSE_RESOLUTION;
    command[RESOLUTION_CHOICE_CMD_VALUE] = handle[3];
    command[RESOLUTION_CHOICE_CMD_PLAYER] = record[PT_PLAYER];
    command[RESOLUTION_CHOICE_CMD_REQUEST] = record[PT_REQUEST];
    h[H_COMMAND] = 0;
    h[H_COMMAND_COUNT] = 1;
    meta[PM_STATUS] = 0;
    meta[PM_OFFER_COUNT] = 0;
    ++meta[PM_REQUEST];
    ++meta[PM_SEMANTIC_DECISIONS];
    ++meta[PM_COMPONENTS];
}
