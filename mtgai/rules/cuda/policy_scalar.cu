// Native-certified scalar responses. rules_policy_scalar_query owns legality;
// this layer leases its result and constructs one ordinary native command.
static_assert(PS_WORDS + FRAME_WORDS + OBJECT_WORDS + SQ_WORDS <= POLICY_RECORD_WORDS,
    "Scalar response lease must fit the existing records arena");

// The native domain certifies complete vectors. Policy staging preserves the
// retained kind/quantity decisions; it never writes the live object's counters.
#define COUNTER_PREFIX (PS_WORDS + FRAME_WORDS + OBJECT_WORDS + SQ_WORDS)
static_assert(COUNTER_PREFIX + 1 + OBJECT_WORDS <= POLICY_RECORD_WORDS,
    "Counter staging must fit the existing records arena");

__device__ bool policy_counter_member(const int *domain, int code) {
    for (int index = 0; index < COUNTER_REMOVAL_CANDIDATES; ++index) {
        if (counter_removal_codes[index] == code) {
            return ((unsigned)domain[2 + index / 32] & (1u << (index % 32))) != 0;
        }
    }
    return false;
}

__device__ int policy_counter_kind(int index) {
    return index == 0   ? 1
           : index == 1 ? 2
           : index == 2 ? 19
           : index == 3 ? 7
           : index == 4 ? 5
           : index == 5 ? 172
                        : 185;
}

__device__ int policy_counter_offers(const int *domain, int prefix, int *offers) {
    int count = 1;
    offers[0] = PF_DECLINE;
    offers[1] = offers[2] = 0;
    for (int kind = 0; kind < 7; ++kind) {
        int selected = (prefix >> (kind * 2)) & 3;
        for (int amount = 1; amount <= 3 - selected; ++amount) {
            int code = prefix + (amount << (kind * 2));
            if (!policy_counter_member(domain, code)) {
                continue;
            }
            offers[count * 3] = PF_SELECT;
            offers[count * 3 + 1] = policy_counter_kind(kind);
            offers[count * 3 + 2] = amount;
            ++count;
        }
    }
    return count;
}

__device__ bool policy_scalar_mode(int mode) {
    return mode == PMODE_CHOOSE_SUBJECT_KEYWORD || mode == PMODE_MANA_COLOR ||
           mode == PMODE_LIFE_PAYMENT || mode == PMODE_LIBRARY_PLACE ||
           mode == PMODE_REMOVE_COUNTERS;
}

__device__ int policy_scalar_keyword_operand(int native_keyword) {
    switch (native_keyword) {
    case KW_TRAMPLE:
        return PKW_TRAMPLE;
    case KW_DEATHTOUCH:
        return PKW_DEATHTOUCH;
    case KW_HEXPROOF:
        return PKW_HEXPROOF;
    case KW_HASTE:
        return PKW_HASTE;
    default:
        return 0;
    }
}

__device__ void policy_scalar_envelope(const int *h, int *record) {
    record[PS_REQUEST] = h[H_CHOICE_REQUEST];
    record[PS_FRAME] = h[H_CHOICE_FRAME];
    record[PS_PLAYER] = h[H_CHOICE_PLAYER];
    record[PS_KIND] = h[H_CHOICE_KIND];
    record[PS_SUBJECT] = h[H_CHOICE_SUBJECT];
    record[PS_SUBJECT_INCARNATION] = h[H_CHOICE_SUBJECT_INCARNATION];
    record[PS_PC] = h[H_PC];
    record[PS_FILTER] = h[H_CHOICE_FILTER];
    record[PS_DEFINITION] = h[H_CHOICE_DEFINITION];
    record[PS_ANSWER] = h[H_CHOICE_ANSWER];
    record[PS_SLOT] = h[H_CHOICE_SLOT];
    record[PS_INCARNATION] = h[H_CHOICE_INCARNATION];
    record[PS_VALUE] = h[H_VALUE];
    record[PS_ACTIVE] = h[H_ACTIVE];
    record[PS_STACK_COUNT] = h[H_STACK_COUNT];
    record[PS_ANNOUNCEMENT_FRAME] = h[H_ANNOUNCEMENT_FRAME];
    record[PS_MANA_ABILITY] = h[H_MANA_ABILITY];
}

__device__ bool policy_scalar_identity(const int *h, const int *objects, const int *stack,
    const int *domain, const int *record, int slots) {
    if (h[H_MODE] != M_OBJECT_CHOICE || h[H_STACK_COUNT] <= 0 || h[H_STACK_COUNT] > QUEUE ||
        h[H_STACK_COUNT] != record[PS_STACK_COUNT]) {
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
        if (frame[word] != record[PS_WORDS + word]) {
            return false;
        }
    }
    // Life's independent trigger can outlive its source. Lease the current
    // model-visible source row without requiring the old frame incarnation.
    int subject = record[PS_KIND] == CHOICE_KIND_OPTIONAL_LIFE_PAYMENT ? frame[FR_SOURCE]
                                                                       : record[PS_SUBJECT];
    if (subject <= 0 || subject >= slots) {
        return false;
    }
    const int *object = objects + subject * OBJECT_WORDS;
    for (int word = 0; word < OBJECT_WORDS; ++word) {
        if (object[word] != record[PS_WORDS + FRAME_WORDS + word]) {
            return false;
        }
    }
    for (int word = 0; word < SQ_WORDS; ++word) {
        if (domain[word] != record[PS_WORDS + FRAME_WORDS + OBJECT_WORDS + word]) {
            return false;
        }
    }
    bool counter = record[PS_KIND] == CHOICE_KIND_COUNTER_REMOVAL;
    if (counter) {
        int origin = frame[FR_SOURCE];
        if (origin <= 0 || origin >= slots) {
            return false;
        }
        for (int word = 0; word < OBJECT_WORDS; ++word) {
            if (objects[origin * OBJECT_WORDS + word] != record[COUNTER_PREFIX + 1 + word]) {
                return false;
            }
        }
    }
    return !domain[SQ_ERROR] && domain[SQ_KIND] == record[PS_KIND] &&
           (counter ? policy_counter_member(domain, record[COUNTER_PREFIX]) : domain[SQ_MASK] > 0);
}

extern "C" __global__ void policy_scalar_menu(const int *headers, const int *all_objects,
    const int *all_stack, const int *all_domain, int *all_meta, int *all_records, int *all_offers,
    int games, int slots) {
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
    const int *stack = all_stack + game * QUEUE * FRAME_WORDS;
    const int *domain = all_domain + game * SQ_WORDS;
    int *record = all_records + game * POLICY_RECORD_WORDS;
    if (policy_scalar_mode(meta[PM_MODE]) && meta[PM_STATUS] == 1 &&
        meta[PM_BOUNDARY_STEPS] == h[H_STEPS]) {
        if (!policy_scalar_identity(h, objects, stack, domain, record, slots)) {
            policy_fault(meta, 9002);
        }
        return;
    }
    int kind = h[H_CHOICE_KIND];
    if (h[H_MODE] != M_OBJECT_CHOICE ||
        (kind != CHOICE_KIND_KEYWORD && kind != CHOICE_KIND_MANA_COLOR &&
            kind != CHOICE_KIND_OPTIONAL_LIFE_PAYMENT && kind != CHOICE_KIND_LIBRARY_PLACEMENT &&
            kind != CHOICE_KIND_COUNTER_REMOVAL)) {
        return;
    }
    bool life = kind == CHOICE_KIND_OPTIONAL_LIFE_PAYMENT;
    bool placement = kind == CHOICE_KIND_LIBRARY_PLACEMENT;
    bool counter = kind == CHOICE_KIND_COUNTER_REMOVAL;
    int subject = h[H_CHOICE_SUBJECT], player = h[H_CHOICE_PLAYER];
    if (life && h[H_STACK_COUNT] > 0 && h[H_STACK_COUNT] <= QUEUE) {
        subject = stack[(h[H_STACK_COUNT] - 1) * FRAME_WORDS + FR_SOURCE];
    }
    if (player < 0 || player >= PLAYER_COUNT || h[H_CHOICE_REQUEST] <= 0 ||
        h[H_CHOICE_ANSWER] != -1 || h[H_STACK_COUNT] <= 0 || h[H_STACK_COUNT] > QUEUE ||
        subject <= 0 || subject >= slots || domain[SQ_KIND] != kind || domain[SQ_ERROR] ||
        (counter ? !policy_counter_member(domain, 0) : domain[SQ_MASK] <= 0) ||
        (!life &&
            objects[subject * OBJECT_WORDS + F_INCARNATION] != h[H_CHOICE_SUBJECT_INCARNATION])) {
        policy_fault(meta, 9002);
        return;
    }
    const int *frame = stack + (h[H_STACK_COUNT] - 1) * FRAME_WORDS;
    if (frame[FR_INSTANCE] != h[H_CHOICE_FRAME] || (!placement && frame[FR_CONTROLLER] != player)) {
        policy_fault(meta, 9002);
        return;
    }
    if (life &&
        (domain[SQ_MASK] != 1 || domain[SQ_AMOUNT] < 0 || domain[SQ_AMOUNT] >= POLICY_OFFERS)) {
        // Never hide a legal amount when the complete interval exceeds offers.
        policy_fault(meta, 9005);
        return;
    }
    if (placement && domain[SQ_MASK] != 3) {
        policy_fault(meta, 9002);
        return;
    }
    bool mana = kind == CHOICE_KIND_MANA_COLOR;
    int *offers = all_offers + game * POLICY_OFFERS * 3;
    int count = 0;
    if (counter) {
        int origin = frame[FR_SOURCE];
        if (origin <= 0 || origin >= slots) {
            policy_fault(meta, 9002);
            return;
        }
        for (int word = 0; word < OBJECT_WORDS; ++word) {
            record[COUNTER_PREFIX + 1 + word] = objects[origin * OBJECT_WORDS + word];
        }
        record[COUNTER_PREFIX] = 0;
        count = policy_counter_offers(domain, 0, offers);
    } else if (life) {
        for (int amount = 0; amount <= domain[SQ_AMOUNT]; ++amount) {
            offers[count * 3] = amount ? PF_SELECT : PF_DECLINE;
            offers[count * 3 + 1] = subject;
            offers[count * 3 + 2] = amount;
            ++count;
        }
    } else if (placement) {
        offers[0] = PF_TOP;
        offers[1] = offers[2] = 0;
        offers[3] = PF_BOTTOM;
        offers[4] = 0;
        offers[5] = 1;
        count = 2;
    } else {
        // Native bit mask certifies the whole keyword/color domain.
        for (int bit = 0; bit < 31; ++bit) {
            if (!(domain[SQ_MASK] & (1 << bit))) {
                continue;
            }
            if (!mana && !policy_scalar_keyword_operand(1 << bit)) {
                policy_fault(meta, 9005);
                return;
            }
            offers[count * 3] = mana ? PF_COLOR : PF_SELECT;
            offers[count * 3 + 1] = subject;
            offers[count * 3 + 2] = mana ? bit : 1 << bit;
            ++count;
        }
    }
    policy_scalar_envelope(h, record);
    for (int word = 0; word < FRAME_WORDS; ++word) {
        record[PS_WORDS + word] = frame[word];
    }
    for (int word = 0; word < OBJECT_WORDS; ++word) {
        record[PS_WORDS + FRAME_WORDS + word] = objects[subject * OBJECT_WORDS + word];
    }
    for (int word = 0; word < SQ_WORDS; ++word) {
        record[PS_WORDS + FRAME_WORDS + OBJECT_WORDS + word] = domain[word];
    }
    meta[PM_MODE] = counter     ? PMODE_REMOVE_COUNTERS
                    : life      ? PMODE_LIFE_PAYMENT
                    : placement ? PMODE_LIBRARY_PLACE
                    : mana      ? PMODE_MANA_COLOR
                                : PMODE_CHOOSE_SUBJECT_KEYWORD;
    meta[PM_ACTOR] = player;
    meta[PM_KIND] = meta[PM_COUNT] = 0;
    meta[PM_CURSOR] = counter ? frame[FR_SOURCE] : life ? subject : 0;
    meta[PM_STATUS] = 1;
    meta[PM_OFFER_COUNT] = count;
    meta[PM_TURN] = h[H_TURN];
    meta[PM_STEP] = h[H_TURN_STEP];
    meta[PM_BOUNDARY_STEPS] = h[H_STEPS];
    ++meta[PM_REQUEST];
    ++meta[PM_DECISION_ID];
}

__device__ void policy_scalar_select(int *h, const int *objects, const int *stack,
    const int *domain, int *meta, int *record, const int *handle, int *command, int *offers,
    int slots) {
    if (!policy_scalar_identity(h, objects, stack, domain, record, slots)) {
        policy_fault(meta, 9002);
        return;
    }
    if (record[PS_KIND] == CHOICE_KIND_COUNTER_REMOVAL) {
        int prefix = record[COUNTER_PREFIX];
        bool finish = handle[2] == PF_DECLINE && !handle[3] && !handle[4];
        if (!finish) {
            int kind = -1;
            for (int index = 0; index < 7; ++index) {
                if (policy_counter_kind(index) == handle[3]) {
                    kind = index;
                }
            }
            if (handle[2] != PF_SELECT || kind < 0 || handle[4] < 1 || handle[4] > 3 ||
                ((prefix >> (kind * 2)) & 3) + handle[4] > 3) {
                policy_fault(meta, 9002);
                return;
            }
            prefix += handle[4] << (kind * 2);
            if (!policy_counter_member(domain, prefix)) {
                policy_fault(meta, 9002);
                return;
            }
            record[COUNTER_PREFIX] = prefix;
            meta[PM_OFFER_COUNT] = policy_counter_offers(domain, prefix, offers);
            finish = meta[PM_OFFER_COUNT] == 1;
        }
        if (!finish) {
            ++meta[PM_REQUEST];
            ++meta[PM_DECISION_ID];
            ++meta[PM_SEMANTIC_DECISIONS];
            ++meta[PM_COMPONENTS];
            return;
        }
        for (int word = 0; word < COMMAND_WORDS; ++word) {
            command[word] = 0;
        }
        command[0] = CMD_CHOOSE_RESOLUTION;
        command[RESOLUTION_CHOICE_CMD_VALUE] = prefix;
        command[RESOLUTION_CHOICE_CMD_PLAYER] = record[PS_PLAYER];
        command[RESOLUTION_CHOICE_CMD_REQUEST] = record[PS_REQUEST];
        h[H_COMMAND] = 0;
        h[H_COMMAND_COUNT] = 1;
        meta[PM_STATUS] = 0;
        meta[PM_OFFER_COUNT] = 0;
        ++meta[PM_REQUEST];
        ++meta[PM_SEMANTIC_DECISIONS];
        ++meta[PM_COMPONENTS];
        return;
    }
    // Validate transport encoding against the complete native-certified domain.
    bool mana = record[PS_KIND] == CHOICE_KIND_MANA_COLOR;
    bool life = record[PS_KIND] == CHOICE_KIND_OPTIONAL_LIFE_PAYMENT;
    bool placement = record[PS_KIND] == CHOICE_KIND_LIBRARY_PLACEMENT;
    int value = handle[4], family = handle[2];
    int source = life ? record[PS_WORDS + FR_SOURCE] : placement ? 0 : record[PS_SUBJECT];
    bool member;
    if (life) {
        member =
            value >= 0 && value <= domain[SQ_AMOUNT] && family == (value ? PF_SELECT : PF_DECLINE);
    } else if (placement) {
        member = (value == 0 && family == PF_TOP) || (value == 1 && family == PF_BOTTOM);
    } else {
        member = (mana ? value >= 0 && value < 31 && (domain[SQ_MASK] & (1 << value))
                       : value > 0 && !(value & (value - 1)) && !(value & ~domain[SQ_MASK])) &&
                 family == (mana ? PF_COLOR : PF_SELECT);
    }
    if (handle[3] != source || !member) {
        policy_fault(meta, 9002);
        return;
    }
    for (int word = 0; word < COMMAND_WORDS; ++word) {
        command[word] = 0;
    }
    command[0] = CMD_CHOOSE_RESOLUTION;
    command[RESOLUTION_CHOICE_CMD_VALUE] = handle[4];
    command[RESOLUTION_CHOICE_CMD_PLAYER] = record[PS_PLAYER];
    command[RESOLUTION_CHOICE_CMD_REQUEST] = record[PS_REQUEST];
    h[H_COMMAND] = 0;
    h[H_COMMAND_COUNT] = 1;
    meta[PM_STATUS] = 0;
    meta[PM_OFFER_COUNT] = 0;
    ++meta[PM_REQUEST];
    ++meta[PM_SEMANTIC_DECISIONS];
    ++meta[PM_COMPONENTS];
}
