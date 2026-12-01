// Native effect_discard already certified each eligible hand lifetime in options.
// This adapter leases that exact resolution request; only native commands commit.
static_assert(PD_WORDS + FRAME_WORDS <= POLICY_RECORD_WORDS,
    "Discard lease and complete frame must fit the existing records arena");
// PD_* offsets are emitted from the named policy_schema.DISCARD_LEASE contract.

__device__ bool policy_discard_mode(int mode) {
    return mode == PMODE_EFFECT_DISCARD || mode == PMODE_REVEAL_DISCARD;
}

__device__ bool policy_discard_identity(const int *h, const int *objects, const int *stack,
    const int *domain, const int *record, int slots) {
    if (h[H_MODE] != M_OBJECT_CHOICE || !h[H_STACK_COUNT] ||
        h[H_CHOICE_REQUEST] != record[PD_REQUEST] || h[H_CHOICE_FRAME] != record[PD_FRAME] ||
        h[H_CHOICE_PLAYER] != record[PD_PLAYER] || h[H_CHOICE_KIND] != record[PD_KIND] ||
        h[H_CHOICE_SUBJECT] != record[PD_SUBJECT] ||
        h[H_CHOICE_SUBJECT_INCARNATION] != record[PD_SUBJECT_INCARNATION] ||
        h[H_PC] != record[PD_PC] ||
        (record[PD_KIND] == CHOICE_KIND_REVEALED_HAND_DISCARD &&
            h[H_CHOICE_FILTER] != record[PD_OWNER])) {
        return false;
    }
    const int *frame = stack + (h[H_STACK_COUNT] - 1) * FRAME_WORDS;
    if (record[PD_KIND] == CHOICE_KIND_GROUPED_DISCARD) {
        for (int word = 0; word < FRAME_WORDS; ++word) {
            if (frame[word] != record[PD_WORDS + word]) {
                return false;
            }
        }
        if (domain[SQ_KIND] != CHOICE_KIND_GROUPED_DISCARD || domain[SQ_ERROR] ||
            domain[SQ_MASK] != record[PD_REMAINING] ||
            domain[SQ_AMOUNT] != record[PD_PRIOR_COUNT] ||
            domain[SQ_RESTRICTION] != record[PD_PRIOR_NONLAND] ||
            domain[SQ_RED_BONUS] != record[PD_GROUP_FIRST]) {
            return false;
        }
        int first = record[PD_GROUP_FIRST];
        int incarnation = record[PD_GROUP_FIRST_INCARNATION];
        if (frame[FR_GROUPED_DISCARD_FIRST_SLOT] != first ||
            frame[FR_GROUPED_DISCARD_FIRST_INCARNATION] != incarnation || first < 0 ||
            first >= slots || (!first && incarnation) ||
            (first && (objects[first * OBJECT_WORDS + F_ZONE] != Z_HAND ||
                          objects[first * OBJECT_WORDS + F_OWNER] != record[PD_OWNER] ||
                          objects[first * OBJECT_WORDS + F_INCARNATION] != incarnation))) {
            return false;
        }
    }
    return frame[FR_INSTANCE] == record[PD_FRAME] && frame[FR_SOURCE] == record[PD_SOURCE] &&
           frame[FR_INCARNATION] == record[PD_INCARNATION] &&
           frame[FR_CONTROLLER] == record[PD_CONTROLLER];
}

extern "C" __global__ void policy_effect_discard_menu(const int *headers, const int *all_objects,
    const int *all_stack, const int *all_options, const int *all_domain, int *all_meta,
    int *all_records, int *all_offers, int games, int slots) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    const int *h = headers + game * HEADER_WORDS;
    int *meta = all_meta + game * PM_WORDS;
    if (h[H_MODE] != M_OBJECT_CHOICE || h[H_COMMAND] != h[H_COMMAND_COUNT] || meta[PM_ERROR] ||
        (h[H_CHOICE_KIND] != CHOICE_KIND_OPTIONAL_DISCARD &&
            h[H_CHOICE_KIND] != CHOICE_KIND_MANDATORY_DISCARD &&
            h[H_CHOICE_KIND] != CHOICE_KIND_REVEALED_HAND_DISCARD &&
            h[H_CHOICE_KIND] != CHOICE_KIND_GROUPED_DISCARD)) {
        return;
    }
    int *record = all_records + game * POLICY_RECORD_WORDS;
    const int *stack = all_stack + game * QUEUE * FRAME_WORDS;
    const int *objects = all_objects + (long long)game * slots * OBJECT_WORDS;
    const int *domain = all_domain + game * SQ_WORDS;
    if (policy_discard_mode(meta[PM_MODE]) && meta[PM_STATUS] == 1 &&
        meta[PM_BOUNDARY_STEPS] == h[H_STEPS]) {
        if (!policy_discard_identity(h, objects, stack, domain, record, slots)) {
            policy_fault(meta, 9002);
        }
        return;
    }
    int player = h[H_CHOICE_PLAYER];
    bool revealed = h[H_CHOICE_KIND] == CHOICE_KIND_REVEALED_HAND_DISCARD;
    int owner = revealed ? h[H_CHOICE_FILTER] : player;
    if (player < 0 || player >= PLAYER_COUNT || owner < 0 || owner >= PLAYER_COUNT ||
        !h[H_STACK_COUNT] || h[H_CHOICE_REQUEST] <= 0) {
        policy_fault(meta, 9004);
        return;
    }
    const int *frame = stack + (h[H_STACK_COUNT] - 1) * FRAME_WORDS;
    if (frame[FR_INSTANCE] != h[H_CHOICE_FRAME]) {
        policy_fault(meta, 9002);
        return;
    }
    bool grouped = h[H_CHOICE_KIND] == CHOICE_KIND_GROUPED_DISCARD;
    if (grouped && (domain[SQ_KIND] != CHOICE_KIND_GROUPED_DISCARD || domain[SQ_ERROR] ||
                       domain[SQ_MASK] <= 0)) {
        policy_fault(meta, 9002);
        return;
    }
    int first = grouped ? frame[FR_GROUPED_DISCARD_FIRST_SLOT] : 0;
    int first_incarnation = grouped ? frame[FR_GROUPED_DISCARD_FIRST_INCARNATION] : 0;
    if (first < 0 || first >= slots || (!first && first_incarnation) ||
        (first && (objects[first * OBJECT_WORDS + F_ZONE] != Z_HAND ||
                      objects[first * OBJECT_WORDS + F_OWNER] != owner ||
                      objects[first * OBJECT_WORDS + F_INCARNATION] != first_incarnation))) {
        policy_fault(meta, 9002);
        return;
    }
    const int *options = all_options + game * slots;
    int *offers = all_offers + game * POLICY_OFFERS * 3;
    int count = 0;
    if (h[H_CHOICE_KIND] == CHOICE_KIND_OPTIONAL_DISCARD) {
        offers[0] = PF_DECLINE;
        offers[1] = offers[2] = 0;
        ++count;
    }
    for (int slot = 1; slot < slots; ++slot) {
        if (!options[slot]) {
            continue;
        }
        const int *object = objects + slot * OBJECT_WORDS;
        if ((grouped && slot == first) || object[F_ZONE] != Z_HAND || object[F_OWNER] != owner ||
            object[F_INCARNATION] != options[slot]) {
            policy_fault(meta, 9002);
            return;
        }
        if (count == POLICY_OFFERS) {
            policy_fault(meta, 9008);
            return;
        }
        if (count >= POLICY_OFFERS) {
            policy_fault(meta, 9008);
            return;
        }
        offers[count * 3] = revealed ? PF_SELECT : PF_DISCARD;
        offers[count * 3 + 1] = slot;
        offers[count * 3 + 2] = options[slot];
        ++count;
    }
    if (!count) {
        policy_fault(meta, 9005);
        return;
    }
    record[PD_REQUEST] = h[H_CHOICE_REQUEST];
    record[PD_FRAME] = h[H_CHOICE_FRAME];
    record[PD_PLAYER] = player;
    record[PD_KIND] = h[H_CHOICE_KIND];
    record[PD_SUBJECT] = h[H_CHOICE_SUBJECT];
    record[PD_SUBJECT_INCARNATION] = h[H_CHOICE_SUBJECT_INCARNATION];
    record[PD_PC] = h[H_PC];
    record[PD_SOURCE] = frame[FR_SOURCE];
    record[PD_INCARNATION] = frame[FR_INCARNATION];
    record[PD_CONTROLLER] = frame[FR_CONTROLLER];
    record[PD_OWNER] = owner;
    record[PD_GROUP_FIRST] = first;
    record[PD_GROUP_FIRST_INCARNATION] = first_incarnation;
    record[PD_REMAINING] = grouped ? domain[SQ_MASK] : 0;
    record[PD_PRIOR_COUNT] = grouped ? domain[SQ_AMOUNT] : 0;
    record[PD_PRIOR_NONLAND] = grouped ? domain[SQ_RESTRICTION] : 0;
    if (grouped) {
        for (int word = 0; word < FRAME_WORDS; ++word) {
            record[PD_WORDS + word] = frame[word];
        }
    }
    meta[PM_MODE] = revealed ? PMODE_REVEAL_DISCARD : PMODE_EFFECT_DISCARD;
    meta[PM_ACTOR] = player;
    meta[PM_KIND] = meta[PM_COUNT] = 0;
    // Retained DECLINE uses the effect origin; DISCARD uses its chosen hand card.
    meta[PM_CURSOR] = frame[FR_SOURCE];
    meta[PM_STATUS] = 1;
    meta[PM_OFFER_COUNT] = count;
    meta[PM_TURN] = h[H_TURN];
    meta[PM_STEP] = h[H_TURN_STEP];
    meta[PM_BOUNDARY_STEPS] = h[H_STEPS];
    ++meta[PM_REQUEST];
    ++meta[PM_DECISION_ID];
}

__device__ void policy_effect_discard_select(int *h, const int *objects, const int *stack,
    const int *options, const int *domain, int *meta, const int *record, const int *handle,
    int *command, int slots) {
    if (!policy_discard_identity(h, objects, stack, domain, record, slots)) {
        policy_fault(meta, 9002);
        return;
    }
    int slot = handle[3], incarnation = handle[4];
    bool decline = handle[2] == PF_DECLINE && slot == 0 && incarnation == 0 &&
                   record[PD_KIND] == CHOICE_KIND_OPTIONAL_DISCARD;
    int family = record[PD_KIND] == CHOICE_KIND_REVEALED_HAND_DISCARD ? PF_SELECT : PF_DISCARD;
    bool discard =
        handle[2] == family &&
        (record[PD_KIND] != CHOICE_KIND_GROUPED_DISCARD || slot != record[PD_GROUP_FIRST]) &&
        slot > 0 && slot < slots && options[slot] > 0 && incarnation == options[slot] &&
        objects[slot * OBJECT_WORDS + F_INCARNATION] == incarnation &&
        objects[slot * OBJECT_WORDS + F_ZONE] == Z_HAND &&
        objects[slot * OBJECT_WORDS + F_OWNER] == record[PD_OWNER];
    if (!decline && !discard) {
        policy_fault(meta, 9002);
        return;
    }
    command[0] = CMD_CHOOSE_OBJECT;
    command[OBJECT_CHOICE_CMD_SLOT] = slot;
    command[OBJECT_CHOICE_CMD_INCARNATION] = incarnation;
    command[OBJECT_CHOICE_CMD_PLAYER] = record[PD_PLAYER];
    command[OBJECT_CHOICE_CMD_REQUEST] = record[PD_REQUEST];
    h[H_COMMAND] = 0;
    h[H_COMMAND_COUNT] = 1;
    meta[PM_STATUS] = 0;
    meta[PM_OFFER_COUNT] = 0;
    ++meta[PM_REQUEST];
    ++meta[PM_SEMANTIC_DECISIONS];
    ++meta[PM_COMPONENTS];
}
