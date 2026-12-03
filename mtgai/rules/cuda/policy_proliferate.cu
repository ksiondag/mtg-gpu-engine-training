// Native preflight owns membership. Policy leases the published subset domain;
// each SELECT/CONFIRM is one ordinary native resolution command.
static_assert(PPR_WORDS <= POLICY_RECORD_WORDS, "Proliferate lease fits existing records");

__device__ bool policy_proliferate_identity(const int *h, const int *objects, const int *stack,
    const int *options, const int *domain, const int *record, int slots) {
    if (slots > POLICY_PHYSICAL_SLOTS || h[H_MODE] != M_OBJECT_CHOICE ||
        h[H_CHOICE_KIND] != CHOICE_KIND_PROLIFERATE || h[H_STACK_COUNT] <= 0 ||
        h[H_STACK_COUNT] > QUEUE || h[H_CHOICE_REQUEST] != record[PL_REQUEST] ||
        h[H_CHOICE_FRAME] != record[PL_FRAME] || h[H_CHOICE_PLAYER] != record[PL_PLAYER] ||
        h[H_PC] != record[PL_PC] || h[H_CHOICE_SUBJECT] || h[H_CHOICE_SUBJECT_INCARNATION] ||
        h[H_CHOICE_ANSWER] != -1 || h[H_CHOICE_SLOT]) {
        return false;
    }
    const int *frame = stack + (h[H_STACK_COUNT] - 1) * FRAME_WORDS;
    for (int word = 0; word < FRAME_WORDS; ++word) {
        if (frame[word] != record[PPR_FRAME + word]) {
            return false;
        }
    }
    for (int word = 0; word < SQ_WORDS; ++word) {
        if (domain[word] != record[PPR_DOMAIN + word]) {
            return false;
        }
    }
    for (int word = 0; word < PLAYER_COUNT * 5; ++word) {
        if (h[H_PLAYER_COUNTER0_POISON + word] != record[PPR_PLAYERS + word]) {
            return false;
        }
    }
    for (int slot = 0; slot < slots; ++slot) {
        if (options[slot] != record[PPR_OPTIONS + slot] ||
            objects[slot * OBJECT_WORDS + F_INCARNATION] != record[PPR_LIFETIMES + slot] ||
            objects[slot * OBJECT_WORDS + F_DEFINITION] != record[PPR_DEFINITIONS + slot]) {
            return false;
        }
    }
    return !domain[PQ_ERROR] && domain[PQ_KIND] == CHOICE_KIND_PROLIFERATE &&
           domain[PQ_REMAINING] > 0;
}

extern "C" __global__ void policy_proliferate_menu(const int *headers, const int *all_objects,
    const int *all_stack, const int *all_options, const int *all_domain, int *all_history,
    int *all_meta, int *all_records, int *all_offers, int games, int slots) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    const int *h = headers + game * HEADER_WORDS;
    int *meta = all_meta + game * PM_WORDS;
    if (h[H_MODE] != M_OBJECT_CHOICE || h[H_CHOICE_KIND] != CHOICE_KIND_PROLIFERATE ||
        h[H_COMMAND] != h[H_COMMAND_COUNT] || meta[PM_ERROR]) {
        return;
    }
    const int *objects = all_objects + (long long)game * slots * OBJECT_WORDS;
    const int *stack = all_stack + game * QUEUE * FRAME_WORDS;
    const int *options = all_options + game * slots;
    const int *domain = all_domain + game * SQ_WORDS;
    int *record = all_records + game * POLICY_RECORD_WORDS;
    if (meta[PM_MODE] == PMODE_PROLIFERATE && meta[PM_STATUS] == 1 &&
        meta[PM_BOUNDARY_STEPS] == h[H_STEPS]) {
        if (!policy_proliferate_identity(h, objects, stack, options, domain, record, slots)) {
            policy_fault(meta, 9002);
        }
        return;
    }
    if (slots > POLICY_PHYSICAL_SLOTS || h[H_STACK_COUNT] <= 0 || h[H_STACK_COUNT] > QUEUE ||
        domain[PQ_ERROR] || domain[PQ_KIND] != CHOICE_KIND_PROLIFERATE ||
        domain[PQ_REMAINING] <= 0) {
        policy_fault(meta, 9002);
        return;
    }
    const int *frame = stack + (h[H_STACK_COUNT] - 1) * FRAME_WORDS;
    int *history = all_history + game * 3;
    if (history[0] != h[H_CHOICE_FRAME] || history[1] != h[H_PC]) {
        history[0] = h[H_CHOICE_FRAME];
        history[1] = h[H_PC];
        // A fresh adapter first attached at this pending choice has no proof
        // this is the first iteration. Earlier owned semantic decisions do.
        history[2] = meta[PM_DECISION_ID] > 0 ? domain[PQ_REMAINING] : -1;
    }
    record[PL_REQUEST] = h[H_CHOICE_REQUEST];
    record[PL_FRAME] = h[H_CHOICE_FRAME];
    record[PL_PLAYER] = h[H_CHOICE_PLAYER];
    record[PL_PC] = h[H_PC];
    record[PL_SOURCE] = frame[FR_SOURCE];
    record[PL_INCARNATION] = frame[FR_INCARNATION];
    record[PL_INITIAL_TOTAL] = history[2];
    for (int word = 0; word < FRAME_WORDS; ++word) {
        record[PPR_FRAME + word] = frame[word];
    }
    for (int word = 0; word < SQ_WORDS; ++word) {
        record[PPR_DOMAIN + word] = domain[word];
    }
    for (int word = 0; word < PLAYER_COUNT * 5; ++word) {
        record[PPR_PLAYERS + word] = h[H_PLAYER_COUNTER0_POISON + word];
    }
    int *offers = all_offers + game * POLICY_OFFERS * 3;
    offers[0] = PF_CONFIRM;
    offers[1] = offers[2] = 0;
    int count = 1;
    for (int slot = 0; slot < slots; ++slot) {
        record[PPR_OPTIONS + slot] = options[slot];
        record[PPR_LIFETIMES + slot] = objects[slot * OBJECT_WORDS + F_INCARNATION];
        record[PPR_DEFINITIONS + slot] = objects[slot * OBJECT_WORDS + F_DEFINITION];
        if (slot && options[slot] > 0) {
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
    for (int player = 0; player < PLAYER_COUNT; ++player) {
        if (domain[PQ_ELIGIBLE_PLAYERS] & (1 << player)) {
            if (count >= POLICY_OFFERS) {
                policy_fault(meta, 9008);
                return;
            }
            offers[count * 3] = PF_SELECT;
            offers[count * 3 + 1] = TARGET_SELECTION_PLAYER0 - player;
            offers[count * 3 + 2] = 0;
            ++count;
        }
    }
    meta[PM_MODE] = PMODE_PROLIFERATE;
    meta[PM_ACTOR] = h[H_CHOICE_PLAYER];
    meta[PM_KIND] = meta[PM_COUNT] = 0;
    meta[PM_CURSOR] = frame[FR_SOURCE];
    meta[PM_STATUS] = 1;
    meta[PM_OFFER_COUNT] = count;
    meta[PM_TURN] = h[H_TURN];
    meta[PM_STEP] = h[H_TURN_STEP];
    meta[PM_BOUNDARY_STEPS] = h[H_STEPS];
    ++meta[PM_REQUEST];
    ++meta[PM_DECISION_ID];
}

__device__ void policy_proliferate_select(int *h, const int *objects, const int *stack,
    const int *options, const int *domain, int *meta, const int *record, const int *handle,
    int *command, int slots) {
    if (!policy_proliferate_identity(h, objects, stack, options, domain, record, slots)) {
        policy_fault(meta, 9002);
        return;
    }
    int slot = handle[3], value = 0;
    bool confirm = handle[2] == PF_CONFIRM && !slot && !handle[4];
    bool permanent = handle[2] == PF_SELECT && slot > 0 && slot < slots && options[slot] > 0 &&
                     handle[4] == options[slot];
    int player = TARGET_SELECTION_PLAYER0 - slot;
    bool player_choice = handle[2] == PF_SELECT && !handle[4] && player >= 0 &&
                         player < PLAYER_COUNT && (domain[PQ_ELIGIBLE_PLAYERS] & (1 << player));
    if (permanent) {
        value = slot;
    } else if (player_choice) {
        value = -player - 1;
    } else if (!confirm) {
        policy_fault(meta, 9002);
        return;
    }
    for (int word = 0; word < COMMAND_WORDS; ++word) {
        command[word] = 0;
    }
    command[0] = CMD_CHOOSE_RESOLUTION;
    command[RESOLUTION_CHOICE_CMD_VALUE] = value;
    command[RESOLUTION_CHOICE_CMD_PLAYER] = record[PL_PLAYER];
    command[RESOLUTION_CHOICE_CMD_REQUEST] = record[PL_REQUEST];
    h[H_COMMAND] = 0;
    h[H_COMMAND_COUNT] = 1;
    meta[PM_STATUS] = 0;
    meta[PM_OFFER_COUNT] = 0;
    ++meta[PM_REQUEST];
    ++meta[PM_SEMANTIC_DECISIONS];
    ++meta[PM_COMPONENTS];
}
