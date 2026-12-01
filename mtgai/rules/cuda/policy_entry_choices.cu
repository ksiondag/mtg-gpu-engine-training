// Native pre-entry copy/witness choices. Derived domains and envelope leases
// reuse the records arena; model operands never carry a hidden definition.
static_assert(EC_END <= POLICY_RECORD_WORDS, "Entry lease must fit policy records");

__device__ bool policy_entry_choice_mode(int mode) {
    return mode == PMODE_ENTRY_COPY || mode == PMODE_BEHOLD || mode == PMODE_RETURN_LAND_BEHOLD ||
           mode == PMODE_LINKED_AURA_RETURN;
}

__device__ void policy_entry_envelope(const int *h, const int *objects, int *record) {
    record[EC_REQUEST] = h[H_CHOICE_REQUEST];
    record[EC_FRAME] = h[H_CHOICE_FRAME];
    record[EC_PLAYER] = h[H_CHOICE_PLAYER];
    record[EC_KIND] = h[H_CHOICE_KIND];
    record[EC_SUBJECT] = h[H_CHOICE_SUBJECT];
    record[EC_SUBJECT_INCARNATION] = h[H_CHOICE_SUBJECT_INCARNATION];
    record[EC_PC] = h[H_PC];
    record[EC_FILTER] = h[H_CHOICE_FILTER];
    record[EC_DEFINITION] = h[H_CHOICE_DEFINITION];
    record[EC_ANSWER] = h[H_CHOICE_ANSWER];
    record[EC_SLOT] = h[H_CHOICE_SLOT];
    record[EC_INCARNATION] = h[H_CHOICE_INCARNATION];
    record[EC_ENTRY_ANNOUNCEMENT] = h[H_ENTRY_ANNOUNCEMENT];
    record[EC_STACK_COUNT] = h[H_STACK_COUNT];
    const int *source = objects + h[H_CHOICE_SUBJECT] * OBJECT_WORDS;
    record[EC_SOURCE_ZONE] = source[F_ZONE];
    record[EC_SOURCE_CONTROLLER] = source[F_CONTROLLER];
    record[EC_SOURCE_DEFINITION] = source[F_DEFINITION];
}

// Private records tail owns the actual source/entry scratch and, when present,
// its ended exile-duration row. This phase cannot overlap another records owner.
__device__ int policy_entry_duration_index(const int *h) {
    for (int index = 0; index < ZONE_DURATIONS; ++index) {
        const int *row = h + ZONE_DURATION_HEADER + index * ZONE_DURATION_WORDS;
        if (row[ZD_SOURCE] && row[ZD_TARGET] == h[H_CHOICE_SUBJECT] &&
            row[ZD_TARGET_INCARNATION] == h[H_CHOICE_SUBJECT_INCARNATION]) {
            return index;
        }
    }
    return -1;
}

__device__ void policy_entry_context(
    const int *h, const int *objects, const int *turn_objects, int *record) {
    int subject = h[H_CHOICE_SUBJECT];
    for (int word = 0; word < OBJECT_WORDS; ++word) {
        record[EC_OBJECT + word] = objects[subject * OBJECT_WORDS + word];
    }
    for (int word = 0; word < TURN_OBJECT_WORDS; ++word) {
        record[EC_TURN + word] = turn_objects[subject * TURN_OBJECT_WORDS + word];
    }
    int index = policy_entry_duration_index(h);
    record[EC_DURATION_INDEX] = index;
    for (int word = 0; word < ZONE_DURATION_WORDS; ++word) {
        record[EC_DURATION + word] =
            index < 0 ? 0 : h[ZONE_DURATION_HEADER + index * ZONE_DURATION_WORDS + word];
    }
}

__device__ bool policy_entry_choice_identity(const int *h, const int *objects,
    const int *turn_objects, const int *stack, const int *options, const int *domain,
    const int *record, int slots) {
    int subject = h[H_CHOICE_SUBJECT];
    if (h[H_MODE] != M_OBJECT_CHOICE || subject <= 0 || subject >= slots || h[H_STACK_COUNT] < 0 ||
        h[H_STACK_COUNT] > QUEUE ||
        objects[subject * OBJECT_WORDS + F_INCARNATION] != record[EC_SUBJECT_INCARNATION]) {
        return false;
    }
    int envelope[EC_MODE];
    policy_entry_envelope(h, objects, envelope);
    for (int word = 0; word < EC_MODE; ++word) {
        if (envelope[word] != record[word]) {
            return false;
        }
    }
    for (int word = 0; word < OBJECT_WORDS; ++word) {
        if (record[EC_OBJECT + word] != objects[subject * OBJECT_WORDS + word]) {
            return false;
        }
    }
    for (int word = 0; word < TURN_OBJECT_WORDS; ++word) {
        if (record[EC_TURN + word] != turn_objects[subject * TURN_OBJECT_WORDS + word]) {
            return false;
        }
    }
    int duration = policy_entry_duration_index(h);
    if (record[EC_DURATION_INDEX] != duration) {
        return false;
    }
    for (int word = 0; word < ZONE_DURATION_WORDS; ++word) {
        if (record[EC_DURATION + word] !=
            (duration < 0 ? 0 : h[ZONE_DURATION_HEADER + duration * ZONE_DURATION_WORDS + word])) {
            return false;
        }
    }
    const int *frame = h[H_STACK_COUNT] ? stack + (h[H_STACK_COUNT] - 1) * FRAME_WORDS : nullptr;
    if (h[H_CHOICE_FRAME] && (!frame || frame[FR_INSTANCE] != h[H_CHOICE_FRAME])) {
        return false;
    }
    for (int word = 0; word < FRAME_WORDS; ++word) {
        if (record[EC_WORDS + word] != (frame ? frame[word] : 0)) {
            return false;
        }
    }
    const int *saved = record + EC_WORDS + FRAME_WORDS;
    if (record[EC_KIND] != CHOICE_KIND_ENTRY_COPY) {
        for (int word = 0; word < EB_WORDS + slots * EW_WORDS; ++word) {
            if (saved[word] != domain[word]) {
                return false;
            }
        }
        if (domain[EB_KIND] != record[EC_KIND] || domain[EB_ERROR]) {
            return false;
        }
        if (record[EC_KIND] == CHOICE_KIND_ENTRY_BEHOLD) {
            return true;
        }
    }
    for (int slot = 0; slot < slots; ++slot) {
        const int *row = saved + EB_WORDS + slot * EW_WORDS;
        int expected = record[EC_KIND] == CHOICE_KIND_ENTRY_COPY ? row[EW_ACCEPTED]
                       : row[EW_ACCEPTED]                        ? row[EW_INCARNATION]
                                                                 : 0;
        if (expected != options[slot] ||
            (slot && options[slot] &&
                (options[slot] < 0 || objects[slot * OBJECT_WORDS + F_ZONE] != Z_BATTLEFIELD ||
                    objects[slot * OBJECT_WORDS + F_INCARNATION] != options[slot] ||
                    objects[slot * OBJECT_WORDS + F_DEFINITION] != row[EW_DEFINITION]))) {
            return false;
        }
    }
    return true;
}

extern "C" __global__ void policy_entry_choice_menu(const int *headers, const int *all_objects,
    const int *all_turn_objects, const int *all_stack, const int *all_options,
    const int *all_domains, int *all_meta, int *all_records, int *all_offers, int games,
    int slots) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    const int *h = headers + game * HEADER_WORDS;
    int *meta = all_meta + game * PM_WORDS;
    if (h[H_COMMAND] != h[H_COMMAND_COUNT] || meta[PM_ERROR]) {
        return;
    }
    const int *objects = all_objects + (long long)game * slots * OBJECT_WORDS;
    const int *turn_objects = all_turn_objects + (long long)game * slots * TURN_OBJECT_WORDS;
    const int *stack = all_stack + game * QUEUE * FRAME_WORDS;
    const int *options = all_options + game * slots;
    const int *domain = all_domains + game * (EB_WORDS + slots * EW_WORDS);
    int *record = all_records + game * POLICY_RECORD_WORDS;
    if (policy_entry_choice_mode(meta[PM_MODE]) && meta[PM_STATUS] == 1 &&
        meta[PM_BOUNDARY_STEPS] == h[H_STEPS]) {
        if (!policy_entry_choice_identity(
                h, objects, turn_objects, stack, options, domain, record, slots)) {
            policy_fault(meta, 9002);
        }
        return;
    }
    bool copy = h[H_CHOICE_KIND] == CHOICE_KIND_ENTRY_COPY;
    bool behold = h[H_CHOICE_KIND] == CHOICE_KIND_ENTRY_BEHOLD;
    bool aura = h[H_CHOICE_KIND] == CHOICE_KIND_OBJECT &&
                h[H_CHOICE_FILTER] == OBJECT_CHOICE_FILTER_EFFECTIVE_AURA_ENTRY_HOST;
    if (h[H_MODE] != M_OBJECT_CHOICE || (!copy && !behold && !aura)) {
        return;
    }
    int source = h[H_CHOICE_SUBJECT], player = h[H_CHOICE_PLAYER];
    if (source <= 0 || source >= slots || player < 0 || player >= PLAYER_COUNT ||
        h[H_CHOICE_REQUEST] <= 0 || h[H_CHOICE_ANSWER] != -1 || h[H_STACK_COUNT] < 0 ||
        h[H_STACK_COUNT] > QUEUE ||
        objects[source * OBJECT_WORDS + F_INCARNATION] != h[H_CHOICE_SUBJECT_INCARNATION]) {
        policy_fault(meta, 9002);
        return;
    }
    const int *frame = h[H_STACK_COUNT] ? stack + (h[H_STACK_COUNT] - 1) * FRAME_WORDS : nullptr;
    if (h[H_CHOICE_FRAME] && (!frame || frame[FR_INSTANCE] != h[H_CHOICE_FRAME])) {
        policy_fault(meta, 9002);
        return;
    }
    int mode = copy ? PMODE_ENTRY_COPY : aura ? PMODE_LINKED_AURA_RETURN : PMODE_BEHOLD;
    // Preserve original81 only for its exact producer. Other genuine native
    // entry contexts use the existing Behold operand grammar as a new domain.
    if (behold && h[H_CHOICE_FRAME] && frame && policy_entry_return_pc(h[H_PC]) &&
        frame[FR_ABILITY] == 208430 && frame[FR_TARGET] == source &&
        frame[FR_TARGET_INCARNATION] == h[H_CHOICE_SUBJECT_INCARNATION] &&
        frame[FR_CONTROLLER] == player) {
        mode = PMODE_RETURN_LAND_BEHOLD;
    }
    if (!copy && (domain[EB_KIND] != h[H_CHOICE_KIND] || domain[EB_ERROR] ||
                     (behold && !domain[EB_DECLINE]) || (aura && domain[EB_DECLINE]))) {
        policy_fault(meta, domain[EB_ERROR] == ERR_STALE ? 9002 : 9008);
        return;
    }
    int *offers = all_offers + game * POLICY_OFFERS * 3;
    offers[0] = PF_DECLINE;
    offers[1] = offers[2] = 0;
    int count = aura ? 0 : 1;
    int *saved = record + EC_WORDS + FRAME_WORDS;
    for (int word = 0; word < EB_WORDS + slots * EW_WORDS; ++word) {
        saved[word] = copy ? 0 : domain[word];
    }
    for (int slot = 0; slot < slots; ++slot) {
        int *row = saved + EB_WORDS + slot * EW_WORDS;
        if (copy) {
            row[EW_ACCEPTED] = options[slot];
            row[EW_INCARNATION] = slot && options[slot] ? options[slot] : 0;
            row[EW_DEFINITION] =
                slot && options[slot] ? objects[slot * OBJECT_WORDS + F_DEFINITION] : 0;
        }
        if (aura && options[slot] != (row[EW_ACCEPTED] ? row[EW_INCARNATION] : 0)) {
            policy_fault(meta, 9002);
            return;
        }
        if (!slot || !row[EW_ACCEPTED]) {
            continue;
        }
        if (count == POLICY_OFFERS || row[EW_INCARNATION] < 0 ||
            objects[slot * OBJECT_WORDS + F_INCARNATION] != row[EW_INCARNATION] ||
            (copy && (objects[slot * OBJECT_WORDS + F_ZONE] != Z_BATTLEFIELD ||
                         row[EW_DEFINITION] <= 0))) {
            policy_fault(meta, 9002);
            return;
        }
        offers[count * 3] = behold ? PF_BEHOLD : PF_SELECT;
        offers[count * 3 + 1] = behold ? source : slot;
        offers[count * 3 + 2] = behold ? slot : row[EW_INCARNATION];
        ++count;
    }
    if (!count) {
        policy_fault(meta, 9002);
        return;
    }
    policy_entry_envelope(h, objects, record);
    policy_entry_context(h, objects, turn_objects, record);
    record[EC_MODE] = mode;
    for (int word = 0; word < FRAME_WORDS; ++word) {
        record[EC_WORDS + word] = frame ? frame[word] : 0;
    }
    meta[PM_MODE] = mode;
    meta[PM_ACTOR] = player;
    meta[PM_KIND] = meta[PM_COUNT] = 0;
    meta[PM_CURSOR] = mode == PMODE_RETURN_LAND_BEHOLD ? source : frame ? frame[FR_SOURCE] : source;
    meta[PM_STATUS] = 1;
    meta[PM_OFFER_COUNT] = count;
    meta[PM_TURN] = h[H_TURN];
    meta[PM_STEP] = h[H_TURN_STEP];
    meta[PM_BOUNDARY_STEPS] = h[H_STEPS];
    ++meta[PM_REQUEST];
    ++meta[PM_DECISION_ID];
}

__device__ void policy_entry_choice_select(int *h, const int *objects, const int *turn_objects,
    const int *stack, const int *options, const int *domain, int *meta, const int *record,
    const int *handle, int *announcements, int capacity, int *command, int slots) {
    if (!policy_entry_choice_identity(
            h, objects, turn_objects, stack, options, domain, record, slots)) {
        policy_fault(meta, 9002);
        return;
    }
    bool copy = record[EC_KIND] == CHOICE_KIND_ENTRY_COPY;
    bool aura = record[EC_KIND] == CHOICE_KIND_OBJECT;
    int slot = copy || aura ? handle[3] : handle[4];
    bool decline = !aura && handle[2] == PF_DECLINE && !handle[3] && !handle[4];
    const int *rows = record + EC_WORDS + FRAME_WORDS + EB_WORDS;
    bool select = slot > 0 && slot < slots && rows[slot * EW_WORDS + EW_ACCEPTED] &&
                  (copy || aura ? handle[2] == PF_SELECT &&
                                      handle[4] == rows[slot * EW_WORDS + EW_INCARNATION]
                                : handle[2] == PF_BEHOLD && handle[3] == record[EC_SUBJECT]);
    if (!decline && !select) {
        policy_fault(meta, 9002);
        return;
    }
    bool land = !record[EC_FRAME] && record[EC_FILTER] != M_ZONE_RETURN;
    if (!copy && !aura && capacity <= POLICY_ENTRY_ANSWER_ROW) {
        // Two rows let every legitimate suspended land retain its original.
        policy_fault(meta, 9008);
        return;
    }
    int answer_row = land && record[EC_ENTRY_ANNOUNCEMENT] == POLICY_ENTRY_ANSWER_ROW
                         ? 0
                         : POLICY_ENTRY_ANSWER_ROW;
    for (int word = 0; word < COMMAND_WORDS; ++word) {
        command[word] = 0;
    }
    command[0] = CMD_CHOOSE_RESOLUTION;
    command[RESOLUTION_CHOICE_CMD_PLAYER] = record[EC_PLAYER];
    command[RESOLUTION_CHOICE_CMD_REQUEST] = record[EC_REQUEST];
    if (aura) {
        command[0] = CMD_CHOOSE_OBJECT;
        command[OBJECT_CHOICE_CMD_PLAYER] = record[EC_PLAYER];
        command[OBJECT_CHOICE_CMD_REQUEST] = record[EC_REQUEST];
        command[OBJECT_CHOICE_CMD_SLOT] = slot;
        command[OBJECT_CHOICE_CMD_INCARNATION] = rows[slot * EW_WORDS + EW_INCARNATION];
    } else if (copy) {
        command[RESOLUTION_CHOICE_CMD_VALUE] = select ? slot : 0;
    } else {
        // Native land entry resumes H_ENTRY_ANNOUNCEMENT after this answer.
        // Keep its original kind/source/payment words intact at any index.
        int *answer = announcements + answer_row * ANNOUNCEMENT_WORDS;
        for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
            answer[word] = 0;
        }
        answer[ANN_KIND] = ANN_KIND_PLAY_LAND;
        answer[ANN_MANA_CHOICE] = -1;
        answer[ANN_SLOT] = record[EC_SUBJECT];
        answer[ANN_INCARNATION] = record[EC_SUBJECT_INCARNATION];
        if (select) {
            answer[ANN_BEHOLD_SLOT] = slot;
            answer[ANN_BEHOLD_INCARNATION] = rows[slot * EW_WORDS + EW_INCARNATION];
            answer[ANN_BEHOLD_DEFINITION] = rows[slot * EW_WORDS + EW_DEFINITION];
        }
        command[RESOLUTION_CHOICE_CMD_VALUE] = answer_row;
        h[H_ANNOUNCEMENT_COUNT] = max(h[H_ANNOUNCEMENT_COUNT], answer_row + 1);
    }
    h[H_COMMAND] = 0;
    h[H_COMMAND_COUNT] = 1;
    meta[PM_STATUS] = 0;
    meta[PM_OFFER_COUNT] = 0;
    ++meta[PM_REQUEST];
    ++meta[PM_SEMANTIC_DECISIONS];
    ++meta[PM_COMPONENTS];
}
