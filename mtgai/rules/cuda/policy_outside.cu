// Actual outside MAY, distinct physical pair, and revealed opponent choice.
// No catalog-owned cards, reveal mutation, or future opponent information.
static_assert(POR_WORDS <= POLICY_RECORD_WORDS, "Outside lease fits existing records");

__device__ bool policy_outside_mode(int mode) {
    return mode == PMODE_OUTSIDE_PAIR || mode == PMODE_OUTSIDE_PICK;
}

__device__ bool policy_outside_identity(const int *h, const int *objects, const int *stack,
    const int *options, const int *domain, const int *record, int slots) {
    if (slots > POLICY_PHYSICAL_SLOTS || h[H_MODE] != M_OBJECT_CHOICE || h[H_STACK_COUNT] <= 0 ||
        h[H_STACK_COUNT] > QUEUE || h[H_STACK_COUNT] != record[PS_STACK_COUNT] ||
        domain[PO_ERROR] || domain[PO_KIND] != record[PS_KIND] || domain[PO_MASK] <= 0 ||
        h[H_OUTSIDE_FORMAT] != record[POR_FORMAT] ||
        (record[PS_KIND] != CHOICE_KIND_OUTSIDE_PICK &&
            (h[H_OUTSIDE_COMPLETE] & (1 << domain[PO_OWNER])) != record[POR_COMPLETE]) ||
        (h[H_VIEWER] >= 0 && h[H_VIEWER] != h[H_CHOICE_PLAYER])) {
        return false;
    }
    int envelope[PS_WORDS];
    policy_scalar_envelope(h, envelope);
    for (int word = 0; word < PS_WORDS; ++word) {
        if (envelope[word] != record[word]) {
            return false;
        }
    }
    const int *frame = stack + (h[H_STACK_COUNT] - 1) * FRAME_WORDS;
    for (int word = 0; word < FRAME_WORDS; ++word) {
        if (frame[word] != record[POR_FRAME + word]) {
            return false;
        }
    }
    int source = frame[FR_SOURCE];
    if (source <= 0 || source >= slots) {
        return false;
    }
    for (int word = 0; word < OBJECT_WORDS; ++word) {
        if (objects[source * OBJECT_WORDS + word] != record[POR_SOURCE + word]) {
            return false;
        }
    }
    for (int word = 0; word < SQ_WORDS; ++word) {
        if (domain[word] != record[POR_DOMAIN + word]) {
            return false;
        }
    }
    // The native requery certifies name/format/eligibility and exact receipt.
    // This prefix additionally leases every physical member and its printing.
    for (int slot = 0; slot < slots; ++slot) {
        if (record[POR_OPTIONS + slot] != options[slot] ||
            record[POR_LIFETIMES + slot] != objects[slot * OBJECT_WORDS + F_INCARNATION] ||
            record[POR_DEFINITIONS + slot] != objects[slot * OBJECT_WORDS + F_DEFINITION]) {
            return false;
        }
    }
    return true;
}

extern "C" __global__ void policy_outside_menu(const int *headers, const int *all_objects,
    const int *all_stack, const int *all_options, const int *all_domain, int *all_meta,
    int *all_records, int *all_offers, int games, int slots) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    const int *h = headers + game * HEADER_WORDS;
    int kind = h[H_CHOICE_KIND];
    int *meta = all_meta + game * PM_WORDS;
    if (h[H_MODE] != M_OBJECT_CHOICE || h[H_COMMAND] != h[H_COMMAND_COUNT] || meta[PM_ERROR] ||
        (kind != CHOICE_KIND_OUTSIDE_MAY && kind != CHOICE_KIND_OUTSIDE_PAIR &&
            kind != CHOICE_KIND_OUTSIDE_PICK)) {
        return;
    }
    const int *objects = all_objects + (long long)game * slots * OBJECT_WORDS;
    const int *stack = all_stack + game * QUEUE * FRAME_WORDS;
    const int *options = all_options + game * slots;
    const int *domain = all_domain + game * SQ_WORDS;
    int *record = all_records + game * POLICY_RECORD_WORDS;
    if (policy_outside_mode(meta[PM_MODE]) && meta[PM_STATUS] == 1 &&
        meta[PM_BOUNDARY_STEPS] == h[H_STEPS]) {
        if (!policy_outside_identity(h, objects, stack, options, domain, record, slots)) {
            policy_fault(meta, 9002);
        }
        return;
    }
    int player = h[H_CHOICE_PLAYER];
    if (slots > POLICY_PHYSICAL_SLOTS || h[H_STACK_COUNT] <= 0 || h[H_STACK_COUNT] > QUEUE ||
        player < 0 || player >= PLAYER_COUNT || domain[PO_KIND] != kind || domain[PO_ERROR] ||
        domain[PO_MASK] <= 0 || (h[H_VIEWER] >= 0 && h[H_VIEWER] != player)) {
        policy_fault(meta, domain[PO_ERROR] ? domain[PO_ERROR] : 9008);
        return;
    }
    const int *frame = stack + (h[H_STACK_COUNT] - 1) * FRAME_WORDS;
    int source = frame[FR_SOURCE];
    if (source <= 0 || source >= slots) {
        policy_fault(meta, 9002);
        return;
    }
    policy_scalar_envelope(h, record);
    for (int word = 0; word < FRAME_WORDS; ++word) {
        record[POR_FRAME + word] = frame[word];
    }
    for (int word = 0; word < OBJECT_WORDS; ++word) {
        record[POR_SOURCE + word] = objects[source * OBJECT_WORDS + word];
    }
    for (int word = 0; word < SQ_WORDS; ++word) {
        record[POR_DOMAIN + word] = domain[word];
    }
    record[POR_FORMAT] = h[H_OUTSIDE_FORMAT];
    record[POR_COMPLETE] = h[H_OUTSIDE_COMPLETE] & (1 << domain[PO_OWNER]);
    int *offers = all_offers + game * POLICY_OFFERS * 3;
    int count = 0;
    bool may = kind == CHOICE_KIND_OUTSIDE_MAY;
    if (may) {
        for (int value = 0; value < 2; ++value) {
            if (domain[PO_MASK] & (1 << value)) {
                if (count >= POLICY_OFFERS) {
                    policy_fault(meta, 9008);
                    return;
                }
                offers[count * 3] = value ? PF_SELECT : PF_DECLINE;
                offers[count * 3 + 1] = 0;
                offers[count * 3 + 2] = value;
                ++count;
            }
        }
    }
    for (int slot = 0; slot < slots; ++slot) {
        record[POR_OPTIONS + slot] = options[slot];
        record[POR_LIFETIMES + slot] = objects[slot * OBJECT_WORDS + F_INCARNATION];
        record[POR_DEFINITIONS + slot] = objects[slot * OBJECT_WORDS + F_DEFINITION];
        if (!may && slot && options[slot] > 0) {
            if (count >= POLICY_OFFERS) {
                policy_fault(meta, 9008);
                return;
            }
            offers[count * 3] = PF_SELECT;
            offers[count * 3 + 1] = slot;
            offers[count * 3 + 2] = options[slot];
            ++count;
        }
    }
    if (!count || (!may && count != domain[PO_MASK])) {
        policy_fault(meta, 9002);
        return;
    }
    meta[PM_MODE] = kind == CHOICE_KIND_OUTSIDE_PICK ? PMODE_OUTSIDE_PICK : PMODE_OUTSIDE_PAIR;
    meta[PM_ACTOR] = player;
    meta[PM_KIND] = meta[PM_COUNT] = 0;
    meta[PM_CURSOR] = source;
    meta[PM_STATUS] = 1;
    meta[PM_OFFER_COUNT] = count;
    meta[PM_TURN] = h[H_TURN];
    meta[PM_STEP] = h[H_TURN_STEP];
    meta[PM_BOUNDARY_STEPS] = h[H_STEPS];
    ++meta[PM_REQUEST];
    ++meta[PM_DECISION_ID];
}

__device__ void policy_outside_select(int *h, const int *objects, const int *stack,
    const int *options, const int *domain, int *meta, const int *record, const int *handle,
    int *command, int slots) {
    if (!policy_outside_identity(h, objects, stack, options, domain, record, slots)) {
        policy_fault(meta, 9002);
        return;
    }
    bool may = record[PS_KIND] == CHOICE_KIND_OUTSIDE_MAY;
    int slot = handle[3], value = handle[4];
    bool valid = may ? slot == 0 && value >= 0 && value <= 1 &&
                           handle[2] == (value ? PF_SELECT : PF_DECLINE) &&
                           (domain[PO_MASK] & (1 << value))
                     : handle[2] == PF_SELECT && slot > 0 && slot < slots && options[slot] > 0 &&
                           value == options[slot];
    if (!valid) {
        policy_fault(meta, 9002);
        return;
    }
    for (int word = 0; word < COMMAND_WORDS; ++word) {
        command[word] = 0;
    }
    command[0] = may ? CMD_CHOOSE_RESOLUTION : CMD_CHOOSE_OBJECT;
    if (may) {
        command[RESOLUTION_CHOICE_CMD_VALUE] = value;
        command[RESOLUTION_CHOICE_CMD_PLAYER] = record[PS_PLAYER];
        command[RESOLUTION_CHOICE_CMD_REQUEST] = record[PS_REQUEST];
    } else {
        command[OBJECT_CHOICE_CMD_SLOT] = slot;
        command[OBJECT_CHOICE_CMD_INCARNATION] = value;
        command[OBJECT_CHOICE_CMD_PLAYER] = record[PS_PLAYER];
        command[OBJECT_CHOICE_CMD_REQUEST] = record[PS_REQUEST];
    }
    h[H_COMMAND] = 0;
    h[H_COMMAND_COUNT] = 1;
    meta[PM_STATUS] = 0;
    meta[PM_OFFER_COUNT] = 0;
    ++meta[PM_REQUEST];
    ++meta[PM_SEMANTIC_DECISIONS];
    ++meta[PM_COMPONENTS];
}
