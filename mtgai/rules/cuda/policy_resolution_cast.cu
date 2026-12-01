// R15 contexts adapt the existing CAST pipeline. Neither native priority nor
// native source zone is rewritten. Complete native queries still own legality.
static_assert(RC_BASE + RC_WORDS <= POLICY_RECORD_WORDS,
    "R15 native parent/budget lease must fit the owned records tail");
static_assert(RC_BASE >= PCT_CURSOR + 1, "R15 lease is disjoint from target context");

__device__ bool policy_resolution_cast_kind(const int *h) {
    return h[H_MODE] == M_OBJECT_CHOICE &&
           (h[H_CHOICE_KIND] == CHOICE_KIND_RESOLUTION_CAST ||
               h[H_CHOICE_KIND] == CHOICE_KIND_RESOLUTION_COPY_CAST);
}

__device__ bool policy_resolution_cast_root_mode(int mode) {
    return mode == PMODE_RESOLUTION_CAST || mode == PMODE_RESOLUTION_COPY_CAST;
}

__device__ bool policy_cast_root_mode(int mode) {
    return mode == PMODE_PRIORITY || policy_resolution_cast_root_mode(mode);
}

__device__ bool policy_cast_window(const int *h) {
    return h[H_MODE] == M_PRIORITY || policy_resolution_cast_kind(h);
}

__device__ int policy_cast_actor(const int *h) {
    if (policy_resolution_cast_kind(h)) {
        return h[H_CHOICE_PLAYER];
    }
    if (h[H_MODE] == M_ANNOUNCEMENT && h[H_RESOLUTION_CAST_FRAME] > 0) {
        return h[H_PRIORITY_RETURN];
    }
    return h[H_PRIORITY];
}

// Source proposals, not legality witnesses. Exact native source permission,
// timing, targets, costs and funded ordinary certificates still follow.
__device__ bool policy_resolution_cast_source(const int *h, const int *object, int slot) {
    if (!policy_resolution_cast_kind(h) || slot <= 0 || object[F_ZONE] != Z_EXILE) {
        return false;
    }
    if (h[H_CHOICE_KIND] == CHOICE_KIND_RESOLUTION_CAST) {
        return slot == h[H_CHOICE_SUBJECT] &&
               object[F_INCARNATION] == h[H_CHOICE_SUBJECT_INCARNATION];
    }
    for (int index = 0; index < 8; ++index) {
        if (h[H_CARD_COPY_0_SLOT + 2 * index] == slot &&
            h[H_CARD_COPY_0_INCARNATION + 2 * index] == object[F_INCARNATION]) {
            return true;
        }
    }
    return false;
}

__device__ bool policy_resolution_cast_shape(
    const int *h, const int *objects, const int *stack, int slots) {
    if (!policy_resolution_cast_kind(h) ||
        !policy_resolution_cast_context(h[H_PC], h[H_CHOICE_KIND]) || h[H_CHOICE_REQUEST] <= 0 ||
        h[H_CHOICE_PLAYER] < 0 || h[H_CHOICE_PLAYER] >= PLAYER_COUNT || h[H_STACK_COUNT] <= 0 ||
        h[H_STACK_COUNT] > QUEUE || h[H_CHOICE_ANSWER] != -1 || h[H_CHOICE_SLOT] ||
        h[H_CHOICE_INCARNATION]) {
        return false;
    }
    const int *parent = stack + (h[H_STACK_COUNT] - 1) * FRAME_WORDS;
    if (parent[FR_VALID] != 1 || parent[FR_INSTANCE] != h[H_CHOICE_FRAME] ||
        parent[FR_CONTROLLER] != h[H_CHOICE_PLAYER]) {
        return false;
    }
    if (h[H_CHOICE_KIND] == CHOICE_KIND_RESOLUTION_CAST) {
        int slot = h[H_CHOICE_SUBJECT];
        return slot > 0 && slot < slots &&
               policy_resolution_cast_source(h, objects + slot * OBJECT_WORDS, slot);
    }
    if (h[H_CARD_COPY_FRAME] != parent[FR_INSTANCE] || h[H_CARD_COPY_BUDGET] <= 0) {
        return false;
    }
    for (int index = 0; index < 8; ++index) {
        int slot = h[H_CARD_COPY_0_SLOT + 2 * index];
        if (slot && (slot <= 0 || slot >= slots ||
                        !policy_resolution_cast_source(h, objects + slot * OBJECT_WORDS, slot))) {
            return false;
        }
    }
    // No original-source live lifetime is required: the native parent owns it.
    return true;
}

__device__ bool policy_resolution_cast_identity(
    const int *h, const int *objects, const int *stack, const int *records, int slots) {
    if (!policy_resolution_cast_shape(h, objects, stack, slots)) {
        return false;
    }
    const int fields[RC_HEADERS] = RC_HEADER_FIELDS;
    for (int word = 0; word < RC_HEADERS; ++word) {
        if (records[RC_BASE + word] != h[fields[word]]) {
            return false;
        }
    }
    const int *parent = stack + (h[H_STACK_COUNT] - 1) * FRAME_WORDS;
    for (int word = 0; word < FRAME_WORDS; ++word) {
        if (records[RC_FRAME + word] != parent[word]) {
            return false;
        }
    }
    return true;
}

extern "C" __global__ void policy_resolution_cast_prepare(const int *headers,
    const int *all_objects, const int *all_stack, int *all_meta, int *all_records, int *all_offers,
    int games, int slots) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    const int *h = headers + game * HEADER_WORDS;
    int *meta = all_meta + game * PM_WORDS;
    if (meta[PM_ERROR] || h[H_COMMAND] != h[H_COMMAND_COUNT] || !policy_resolution_cast_kind(h)) {
        return;
    }
    const int *objects = all_objects + (long long)game * slots * OBJECT_WORDS;
    const int *stack = all_stack + game * QUEUE * FRAME_WORDS;
    int *records = all_records + game * POLICY_RECORD_WORDS;
    bool owned = policy_resolution_cast_root_mode(meta[PM_MODE]) ||
                 (meta[PM_MODE] == PMODE_CAST_MODE || meta[PM_MODE] == PMODE_CAST_X ||
                     meta[PM_MODE] == PMODE_CAST_TARGET || policy_spell_cost_mode(meta[PM_MODE]) ||
                     meta[PM_MODE] == PMODE_SPELL_COST || meta[PM_MODE] == PMODE_HYBRID_CHOOSE);
    if (owned && meta[PM_STATUS] == 1 && meta[PM_BOUNDARY_STEPS] == h[H_STEPS]) {
        if (!policy_resolution_cast_identity(h, objects, stack, records, slots)) {
            policy_fault(meta, 9002);
        }
        return;
    }
    if (!policy_resolution_cast_shape(h, objects, stack, slots)) {
        policy_fault(meta, 9002);
        return;
    }
    const int fields[RC_HEADERS] = RC_HEADER_FIELDS;
    for (int word = 0; word < RC_HEADERS; ++word) {
        records[RC_BASE + word] = h[fields[word]];
    }
    const int *parent = stack + (h[H_STACK_COUNT] - 1) * FRAME_WORDS;
    for (int word = 0; word < FRAME_WORDS; ++word) {
        records[RC_FRAME + word] = parent[word];
    }
    meta[PM_MODE] = h[H_CHOICE_KIND] == CHOICE_KIND_RESOLUTION_COPY_CAST
                        ? PMODE_RESOLUTION_COPY_CAST
                        : PMODE_RESOLUTION_CAST;
    meta[PM_ACTOR] = h[H_CHOICE_PLAYER];
    meta[PM_CURSOR] = parent[FR_SOURCE];
    meta[PM_KIND] = meta[PM_COUNT] = 0;
    meta[PM_STATUS] = 1;
    meta[PM_OFFER_COUNT] = 1;
    meta[PM_TURN] = h[H_TURN];
    meta[PM_STEP] = h[H_TURN_STEP];
    meta[PM_BOUNDARY_STEPS] = h[H_STEPS];
    int *offers = all_offers + game * POLICY_OFFERS * 3;
    offers[0] = PF_DECLINE;
    offers[1] = offers[2] = 0;
    ++meta[PM_REQUEST];
    ++meta[PM_DECISION_ID];
}

__device__ bool policy_resolution_cast_decline(int *h, const int *objects, const int *stack,
    int *meta, const int *records, const int *handle, int *command, int slots) {
    if (!policy_resolution_cast_root_mode(meta[PM_MODE]) || handle[2] != PF_DECLINE) {
        return false;
    }
    if (handle[3] || handle[4] ||
        !policy_resolution_cast_identity(h, objects, stack, records, slots)) {
        policy_fault(meta, 9002);
        return true;
    }
    for (int word = 0; word < COMMAND_WORDS; ++word) {
        command[word] = 0;
    }
    command[0] = CMD_CHOOSE_RESOLUTION;
    command[RESOLUTION_CHOICE_CMD_PLAYER] = h[H_CHOICE_PLAYER];
    command[RESOLUTION_CHOICE_CMD_REQUEST] = h[H_CHOICE_REQUEST];
    h[H_COMMAND] = 0;
    h[H_COMMAND_COUNT] = 1;
    meta[PM_STATUS] = meta[PM_OFFER_COUNT] = 0;
    ++meta[PM_REQUEST];
    ++meta[PM_SEMANTIC_DECISIONS];
    ++meta[PM_COMPONENTS];
    return true;
}
