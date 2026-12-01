// Untargeted native OBJECT and typed MAY frontiers. Native options certify all
// rule/filter constraints. This layer neither targets nor applies protection.
// PR_* comes from policy_schema.RESOLUTION_LEASE; frame and domain follow it.
static_assert(PR_WORDS + FRAME_WORDS + POLICY_PHYSICAL_SLOTS <= POLICY_RECORD_WORDS,
    "Resolution lease must fit the existing per-game records arena");
static_assert(BS_WORDS <= POLICY_RECORD_WORDS,
    "Complete single-search domain must fit the existing per-game records arena");

__device__ bool policy_resolution_mode(int mode) {
    return mode == PMODE_COPY_TARGET || mode == PMODE_EMPOWER || mode == PMODE_MILL_PICK ||
           mode == PMODE_SACRIFICE || mode == PMODE_OPTIONAL_SEARCH ||
           mode == PMODE_OPTIONAL_COUNTER || mode == PMODE_PLAYER_MAY_WHEEL ||
           mode == PMODE_BASIC_SEARCH || mode == PMODE_LIBRARY_SEARCH ||
           mode == PMODE_GROUPED_SEARCH || mode == PMODE_NAMED_GRAVEYARD_COST ||
           mode == PMODE_RETURN_GRAVE_AURA;
}

// The existing single-search lease also holds this native staged domain.
__device__ bool policy_single_search_kind(int kind) {
    return kind == CHOICE_KIND_BASIC_LAND_SEARCH || kind == CHOICE_KIND_ENCHANTMENT_SEARCH ||
           kind == CHOICE_KIND_PLANESWALKER_SEARCH ||
           kind == CHOICE_KIND_COLORLESS_CREATURE_SEARCH ||
           kind == CHOICE_KIND_LAND_GRAVEYARD_SEARCH || kind == CHOICE_KIND_PRIVATE_CARD_SEARCH ||
           kind == CHOICE_KIND_CREATURE_TYPE_SEARCH || policy_group_search_kind(kind);
}

__device__ bool policy_named_cost_kind(int kind) {
    return kind == CHOICE_KIND_NAMED_GRAVEYARD_EXILE_COST;
}

__device__ bool policy_staged_resolution_kind(int kind) {
    return policy_group_search_kind(kind) || policy_named_cost_kind(kind);
}

__device__ bool policy_single_search_optional(int kind) {
    // Native unrestricted searches are mandatory when the library is nonempty.
    // The native service bypasses the choice entirely for an empty library.
    return kind != CHOICE_KIND_PRIVATE_CARD_SEARCH;
}

__device__ bool policy_object_optional(int filter) {
    return filter == OBJECT_CHOICE_FILTER_OPTIONAL_CONTROLLED_TYPE ||
           filter == OBJECT_CHOICE_FILTER_OPTIONAL_MILLED_PERMANENT;
}

__device__ int policy_object_mode(int filter) {
    if (filter == OBJECT_CHOICE_FILTER_CONTROLLED_PLANESWALKER_TOKEN_SUBTYPE) {
        return PMODE_EMPOWER;
    }
    if (filter == OBJECT_CHOICE_FILTER_OPTIONAL_MILLED_PERMANENT) {
        return PMODE_MILL_PICK;
    }
    if (filter == OBJECT_CHOICE_FILTER_OPTIONAL_CONTROLLED_TYPE ||
        filter == OBJECT_CHOICE_FILTER_MANDATORY_CONTROLLED_TYPE ||
        filter == OBJECT_CHOICE_FILTER_GREATEST_MANA_VALUE_CONTROLLED_TYPE) {
        return PMODE_SACRIFICE;
    }
    if (filter == OBJECT_CHOICE_FILTER_AURA_ENTRY_HOST) {
        return PMODE_RETURN_GRAVE_AURA;
    }
    // Other Aura-entry contexts have separate retained or unsupported producers.
    return 0;
}

__device__ void policy_resolution_envelope(const int *h, int *record) {
    record[PR_REQUEST] = h[H_CHOICE_REQUEST];
    record[PR_FRAME] = h[H_CHOICE_FRAME];
    record[PR_PLAYER] = h[H_CHOICE_PLAYER];
    record[PR_KIND] = h[H_CHOICE_KIND];
    record[PR_SUBJECT] = h[H_CHOICE_SUBJECT];
    record[PR_SUBJECT_INCARNATION] = h[H_CHOICE_SUBJECT_INCARNATION];
    record[PR_PC] = h[H_PC];
    record[PR_FILTER] = h[H_CHOICE_FILTER];
    record[PR_DEFINITION] = h[H_CHOICE_DEFINITION];
    record[PR_ANSWER] = h[H_CHOICE_ANSWER];
    record[PR_SLOT] = h[H_CHOICE_SLOT];
    record[PR_INCARNATION] = h[H_CHOICE_INCARNATION];
    record[PR_VALUE] = h[H_VALUE];
    record[PR_ACTIVE] = h[H_ACTIVE];
    record[PR_STACK_COUNT] = h[H_STACK_COUNT];
    record[PR_MILLED_FRAME] = h[H_MILLED_FRAME];
    record[PR_MILLED_PC] = h[H_MILLED_PC];
}

// Native request_spell_copy_target owns the complete current-role domain.
// Zero is KEEP, not removal of an existing target. No synthetic confirmation is
// needed: CHOOSE_OBJECT advances precisely one role in the native copy service.
static_assert(CR_WORDS <= POLICY_RECORD_WORDS, "Complete copy target lease must fit records");
__device__ bool policy_copy_target_shape(
    const int *h, const int *objects, const int *stack, int slots) {
    if (!policy_copy_target_pc(h[H_PC]) || h[H_CHOICE_KIND] != CHOICE_KIND_SPELL_COPY_TARGET ||
        h[H_STACK_COUNT] < 2 || h[H_STACK_COUNT] > QUEUE || slots > POLICY_PHYSICAL_SLOTS ||
        h[H_CHOICE_FILTER] < 0 || h[H_CHOICE_FILTER] >= TARGET_ROLES || h[H_CHOICE_ANSWER] != -1 ||
        h[H_CHOICE_SLOT] || h[H_CHOICE_INCARNATION]) {
        return false;
    }
    const int *parent = stack + (h[H_STACK_COUNT] - 1) * FRAME_WORDS;
    const int *copy = parent - FRAME_WORDS;
    int source = copy[FR_SOURCE];
    if (!parent[FR_VALID] || parent[FR_INSTANCE] != h[H_CHOICE_FRAME] || !copy[FR_VALID] ||
        !copy[FR_SPELL] || copy[FR_INSTANCE] <= 0 || source <= 0 || source >= slots ||
        copy[FR_CONTROLLER] != h[H_CHOICE_PLAYER] || h[H_CHOICE_PLAYER] < 0 ||
        h[H_CHOICE_PLAYER] >= PLAYER_COUNT || source != h[H_CHOICE_SUBJECT] ||
        copy[FR_INCARNATION] != h[H_CHOICE_SUBJECT_INCARNATION]) {
        return false;
    }
    const int *object = objects + source * OBJECT_WORDS;
    return object[F_INCARNATION] == copy[FR_INCARNATION] && object[F_ZONE] == Z_STACK &&
           object[F_SPELL_COPY] == COPY_KIND_SPELL && object[F_DEFINITION] > 0;
}

__device__ bool policy_copy_target_identity(const int *h, const int *objects, const int *stack,
    const int *options, const int *record, int slots) {
    if (!policy_copy_target_shape(h, objects, stack, slots)) {
        return false;
    }
    const int *copy = stack + (h[H_STACK_COUNT] - 2) * FRAME_WORDS;
    for (int word = 0; word < FRAME_WORDS; ++word) {
        if (copy[word] != record[CR_COPY_FRAME + word]) {
            return false;
        }
    }
    const int *object = objects + copy[FR_SOURCE] * OBJECT_WORDS;
    if (object[F_DEFINITION] != record[PR_EXTRA12] ||
        object[F_PRINTED_DEFINITION] != record[PR_EXTRA13]) {
        return false;
    }
    for (int slot = 0; slot < slots; ++slot) {
        if (options[slot] != record[CR_OPTIONS + slot] ||
            (slot && options[slot] &&
                objects[slot * OBJECT_WORDS + F_INCARNATION] != record[CR_LIFETIMES + slot])) {
            return false;
        }
    }
    for (int index = 0; index < h[H_STACK_COUNT]; ++index) {
        const int *candidate = stack + index * FRAME_WORDS;
        if (candidate[FR_INSTANCE] != record[CR_STACK + 2 * index] ||
            candidate[FR_COPY_TARGET_ELIGIBLE] != record[CR_STACK + 2 * index + 1]) {
            return false;
        }
    }
    // Original spell/ability sources may have departed. Their current object
    // lifetimes are deliberately unrelated to the retained native copy frames.
    return true;
}

__device__ void policy_copy_target_menu(const int *h, const int *objects, const int *stack,
    const int *options, int *meta, int *record, int *offers, int slots) {
    if (!policy_copy_target_shape(h, objects, stack, slots) || h[H_CHOICE_REQUEST] <= 0 ||
        (options[0] & ~(TARGET_OPTION_NONE | TARGET_OPTION_PLAYER0 | TARGET_OPTION_PLAYER1))) {
        policy_fault(meta, 9002);
        return;
    }
    const int *parent = stack + (h[H_STACK_COUNT] - 1) * FRAME_WORDS;
    const int *copy = parent - FRAME_WORDS;
    int count = 0;
    if (options[0] & TARGET_OPTION_NONE) {
        if (count >= POLICY_OFFERS) {
            policy_fault(meta, 9008);
            return;
        }
        offers[count * 3] = PF_DECLINE;
        offers[count * 3 + 1] = offers[count * 3 + 2] = 0;
        ++count;
    }
    for (int slot = 0; slot < slots; ++slot) {
        record[CR_OPTIONS + slot] = options[slot];
        record[CR_LIFETIMES + slot] = 0;
        if (!slot || !options[slot]) {
            continue;
        }
        int lifetime = objects[slot * OBJECT_WORDS + F_INCARNATION];
        if (options[slot] != 1 || lifetime <= 0) {
            policy_fault(meta, 9002);
            return;
        }
        record[CR_LIFETIMES + slot] = lifetime;
        if (count >= POLICY_OFFERS) {
            policy_fault(meta, 9008);
            return;
        }
        offers[count * 3] = PF_TARGET;
        offers[count * 3 + 1] = slot;
        offers[count * 3 + 2] = lifetime;
        ++count;
    }
    for (int player = 0; player < PLAYER_COUNT; ++player) {
        if (options[0] & (TARGET_OPTION_PLAYER0 << player)) {
            if (count >= POLICY_OFFERS) {
                policy_fault(meta, 9008);
                return;
            }
            offers[count * 3] = PF_TARGET;
            offers[count * 3 + 1] = TARGET_SELECTION_PLAYER0 - player;
            offers[count * 3 + 2] = 0;
            ++count;
        }
    }
    for (int index = 0; index < h[H_STACK_COUNT]; ++index) {
        const int *candidate = stack + index * FRAME_WORDS;
        int eligible = candidate[FR_COPY_TARGET_ELIGIBLE];
        record[CR_STACK + 2 * index] = candidate[FR_INSTANCE];
        record[CR_STACK + 2 * index + 1] = eligible;
        if (!eligible) {
            continue;
        }
        // Native target selections reserve -1/-2 for players; the stack ability
        // reference is -3-instance. Its original source need not remain alive.
        if (eligible != 1 || !candidate[FR_VALID] || candidate[FR_SPELL] ||
            candidate[FR_INSTANCE] <= 0 || candidate[FR_INSTANCE] > 2147483644) {
            policy_fault(meta, 9002);
            return;
        }
        if (count >= POLICY_OFFERS) {
            policy_fault(meta, 9008);
            return;
        }
        offers[count * 3] = PF_TARGET;
        offers[count * 3 + 1] = -3 - candidate[FR_INSTANCE];
        offers[count * 3 + 2] = 0;
        ++count;
    }
    if (!count) {
        policy_fault(meta, 9005);
        return;
    }
    policy_resolution_envelope(h, record);
    for (int word = 0; word < FRAME_WORDS; ++word) {
        record[PR_WORDS + word] = parent[word];
        record[CR_COPY_FRAME + word] = copy[word];
    }
    const int *object = objects + copy[FR_SOURCE] * OBJECT_WORDS;
    record[PR_ACCEPT_FAMILY] = PF_TARGET;
    record[PR_EXTRA12] = object[F_DEFINITION];
    record[PR_EXTRA13] = object[F_PRINTED_DEFINITION];
    meta[PM_MODE] = PMODE_COPY_TARGET;
    meta[PM_ACTOR] = h[H_CHOICE_PLAYER];
    meta[PM_KIND] = meta[PM_COUNT] = 0;
    meta[PM_CURSOR] = copy[FR_SOURCE];
    meta[PM_STATUS] = 1;
    meta[PM_OFFER_COUNT] = count;
    meta[PM_TURN] = h[H_TURN];
    meta[PM_STEP] = h[H_TURN_STEP];
    meta[PM_BOUNDARY_STEPS] = h[H_STEPS];
    ++meta[PM_REQUEST];
    ++meta[PM_DECISION_ID];
}

__device__ bool policy_copy_target_selected(const int *h, const int *objects, const int *stack,
    const int *options, int family, int target, int lifetime, int slots) {
    if (family == PF_DECLINE) {
        return !target && !lifetime && (options[0] & TARGET_OPTION_NONE);
    }
    if (family != PF_TARGET) {
        return false;
    }
    if (target > 0 && target < slots) {
        return options[target] == 1 && lifetime > 0 &&
               objects[target * OBJECT_WORDS + F_INCARNATION] == lifetime;
    }
    if (lifetime) {
        return false;
    }
    if (target == TARGET_SELECTION_PLAYER0 || target == TARGET_SELECTION_PLAYER1) {
        return options[0] & (TARGET_OPTION_PLAYER0 << (TARGET_SELECTION_PLAYER0 - target));
    }
    for (int index = 0; index < h[H_STACK_COUNT]; ++index) {
        const int *candidate = stack + index * FRAME_WORDS;
        if (candidate[FR_COPY_TARGET_ELIGIBLE] == 1 && candidate[FR_INSTANCE] > 0 &&
            candidate[FR_INSTANCE] <= 2147483644 && target == -3 - candidate[FR_INSTANCE]) {
            return true;
        }
    }
    return false;
}

__device__ bool policy_resolution_identity(const int *h, const int *objects, const int *stack,
    const int *options, const int *record, int slots) {
    if (h[H_MODE] != M_OBJECT_CHOICE || h[H_STACK_COUNT] <= 0 || h[H_STACK_COUNT] > QUEUE ||
        h[H_STACK_COUNT] != record[PR_STACK_COUNT]) {
        return false;
    }
    int envelope[PR_ACCEPT_FAMILY];
    policy_resolution_envelope(h, envelope);
    for (int word = 0; word < PR_ACCEPT_FAMILY; ++word) {
        if (envelope[word] != record[word]) {
            return false;
        }
    }
    const int *frame = stack + (h[H_STACK_COUNT] - 1) * FRAME_WORDS;
    for (int word = 0; word < FRAME_WORDS; ++word) {
        if (frame[word] != record[PR_WORDS + word]) {
            return false;
        }
    }
    if (record[PR_KIND] == CHOICE_KIND_SPELL_COPY_TARGET) {
        return policy_copy_target_identity(h, objects, stack, options, record, slots);
    }
    if (record[PR_KIND] == CHOICE_KIND_OBJECT &&
        record[PR_FILTER] == OBJECT_CHOICE_FILTER_AURA_ENTRY_HOST) {
        int aura = record[PR_DEFINITION];
        if (!policy_entry_grave_aura_pc(h[H_PC]) || aura <= 0 || aura >= slots ||
            objects[aura * OBJECT_WORDS + F_ZONE] != Z_GRAVEYARD ||
            objects[aura * OBJECT_WORDS + F_OWNER] != record[PR_PLAYER] ||
            objects[aura * OBJECT_WORDS + F_INCARNATION] != record[PR_EXTRA12] ||
            objects[aura * OBJECT_WORDS + F_DEFINITION] != record[PR_EXTRA13]) {
            return false;
        }
    }
    bool search = policy_single_search_kind(record[PR_KIND]);
    if (record[PR_KIND] == CHOICE_KIND_OBJECT || search ||
        policy_named_cost_kind(record[PR_KIND])) {
        for (int slot = 0; slot < slots; ++slot) {
            int lifetime = record[PR_WORDS + FRAME_WORDS + slot];
            if (options[slot] != lifetime) {
                return false;
            }
            if (slot && lifetime) {
                bool staged = policy_staged_resolution_kind(record[PR_KIND]) && lifetime < 0;
                if (lifetime == (-2147483647 - 1) || (!staged && lifetime < 0) ||
                    objects[slot * OBJECT_WORDS + F_INCARNATION] !=
                        (staged ? -lifetime : lifetime)) {
                    return false;
                }
            }
        }
    }
    if (search) {
        if (!policy_single_search_mode(h[H_PC], h[H_CHOICE_KIND]) ||
            (h[H_VIEWER] >= 0 && h[H_VIEWER] != record[PR_PLAYER])) {
            return false;
        }
        for (int slot = 0; slot < slots; ++slot) {
            const int *object = objects + slot * OBJECT_WORDS;
            int lifetime =
                slot && object[F_ZONE] == Z_LIBRARY && object[F_OWNER] == record[PR_PLAYER]
                    ? object[F_INCARNATION]
                    : 0;
            int definition = lifetime ? object[F_DEFINITION] : 0;
            if (record[BS_LIBRARY_LIFETIMES + slot] != lifetime ||
                record[BS_LIBRARY_DEFINITIONS + slot] != definition ||
                (options[slot] && slot &&
                    (!lifetime || object[F_TOKEN] != 0 || object[F_SPELL_COPY] != 0))) {
                return false;
            }
        }
    }
    // A resolving source can have departed. Identity belongs to the retained
    // native frame, never a fabricated current battlefield incarnation.
    return true;
}

extern "C" __global__ void policy_resolution_menu(const int *headers, const int *all_objects,
    const int *all_stack, const int *all_options, int *all_meta, int *all_records, int *all_offers,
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
    const int *options = all_options + game * slots;
    int *record = all_records + game * POLICY_RECORD_WORDS;
    if (policy_resolution_mode(meta[PM_MODE]) && meta[PM_STATUS] == 1 &&
        meta[PM_BOUNDARY_STEPS] == h[H_STEPS]) {
        if (!policy_resolution_identity(h, objects, stack, options, record, slots)) {
            policy_fault(meta, 9002);
        }
        return;
    }
    if (h[H_MODE] == M_OBJECT_CHOICE && h[H_CHOICE_KIND] == CHOICE_KIND_SPELL_COPY_TARGET) {
        policy_copy_target_menu(
            h, objects, stack, options, meta, record, all_offers + game * POLICY_OFFERS * 3, slots);
        return;
    }
    if (h[H_MODE] != M_OBJECT_CHOICE ||
        (h[H_CHOICE_KIND] != CHOICE_KIND_OBJECT && h[H_CHOICE_KIND] != CHOICE_KIND_MAY &&
            !policy_single_search_kind(h[H_CHOICE_KIND]) &&
            !policy_named_cost_kind(h[H_CHOICE_KIND]))) {
        return;
    }
    bool search = policy_single_search_kind(h[H_CHOICE_KIND]);
    bool named_cost = policy_named_cost_kind(h[H_CHOICE_KIND]);
    bool object = h[H_CHOICE_KIND] == CHOICE_KIND_OBJECT || search || named_cost;
    if ((search && !policy_single_search_mode(h[H_PC], h[H_CHOICE_KIND])) ||
        (named_cost &&
            !policy_named_cost_context(h[H_PC], h[H_CHOICE_DEFINITION], h[H_CHOICE_FILTER])) ||
        (object && !search && !named_cost && !policy_object_mode(h[H_CHOICE_FILTER]))) {
        return;
    }
    if (h[H_CHOICE_KIND] == CHOICE_KIND_OBJECT &&
        h[H_CHOICE_FILTER] == OBJECT_CHOICE_FILTER_AURA_ENTRY_HOST &&
        !policy_entry_grave_aura_pc(h[H_PC])) {
        return;
    }
    int player = h[H_CHOICE_PLAYER];
    if (player < 0 || player >= PLAYER_COUNT || h[H_CHOICE_REQUEST] <= 0 || h[H_STACK_COUNT] <= 0 ||
        h[H_STACK_COUNT] > QUEUE ||
        (policy_staged_resolution_kind(h[H_CHOICE_KIND])
                ? h[H_CHOICE_ANSWER] < 0 || h[H_CHOICE_ANSWER] >= h[H_CHOICE_FILTER]
                : h[H_CHOICE_ANSWER] != -1) ||
        h[H_CHOICE_SLOT] || h[H_CHOICE_INCARNATION]) {
        policy_fault(meta, 9002);
        return;
    }
    const int *frame = stack + (h[H_STACK_COUNT] - 1) * FRAME_WORDS;
    if (frame[FR_INSTANCE] != h[H_CHOICE_FRAME]) {
        policy_fault(meta, 9002);
        return;
    }
    int mode = 0, accept = 0, order = -1, damage = 0, extra12 = 0, extra13 = 0;
    if (search) {
        if ((h[H_VIEWER] >= 0 && h[H_VIEWER] != player) || player != frame[FR_CONTROLLER] ||
            h[H_CHOICE_SUBJECT] != frame[FR_SOURCE] ||
            h[H_CHOICE_SUBJECT_INCARNATION] != frame[FR_INCARNATION]) {
            policy_fault(meta, 9008);
            return;
        }
        mode = policy_single_search_mode(h[H_PC], h[H_CHOICE_KIND]);
        if (policy_group_search_kind(h[H_CHOICE_KIND])) {
            // Native answer counts staged members. No card has moved yet.
            bool battlefield = h[H_CHOICE_KIND] == CHOICE_KIND_LAND_BATTLEFIELD_GROUP_SEARCH;
            if (battlefield && frame[FR_EVENT_DAMAGE_AMOUNT] <= 1) {
                policy_fault(meta, 9002);
                return;
            }
            int maximum = battlefield ? frame[FR_EVENT_DAMAGE_AMOUNT] - 1 : frame[FR_CHOSEN_X];
            if (h[H_CHOICE_FILTER] != maximum) {
                policy_fault(meta, 9002);
                return;
            }
            extra12 = h[H_CHOICE_FILTER] - h[H_CHOICE_ANSWER];
        }
        for (int slot = 0; slot < slots; ++slot) {
            const int *card = objects + slot * OBJECT_WORDS;
            int lifetime = slot && card[F_ZONE] == Z_LIBRARY && card[F_OWNER] == player
                               ? card[F_INCARNATION]
                               : 0;
            if (lifetime && card[F_DEFINITION] <= 0) {
                policy_fault(meta, 9008);
                return;
            }
            record[BS_LIBRARY_LIFETIMES + slot] = lifetime;
            record[BS_LIBRARY_DEFINITIONS + slot] = lifetime ? card[F_DEFINITION] : 0;
        }
    } else if (named_cost) {
        if (player != frame[FR_CONTROLLER] || h[H_CHOICE_SUBJECT] != frame[FR_SOURCE] ||
            h[H_CHOICE_SUBJECT_INCARNATION] != frame[FR_INCARNATION]) {
            policy_fault(meta, 9002);
            return;
        }
        mode = PMODE_NAMED_GRAVEYARD_COST;
        extra12 = h[H_CHOICE_FILTER] - h[H_CHOICE_ANSWER];
        extra13 = h[H_CHOICE_FILTER];
    } else if (object) {
        mode = policy_object_mode(h[H_CHOICE_FILTER]);
        if (mode == PMODE_RETURN_GRAVE_AURA) {
            int aura = h[H_CHOICE_DEFINITION];
            if (aura <= 0 || aura >= slots ||
                objects[aura * OBJECT_WORDS + F_ZONE] != Z_GRAVEYARD ||
                objects[aura * OBJECT_WORDS + F_OWNER] != player ||
                objects[aura * OBJECT_WORDS + F_DEFINITION] <= 0) {
                policy_fault(meta, 9002);
                return;
            }
            extra12 = objects[aura * OBJECT_WORDS + F_INCARNATION];
            extra13 = objects[aura * OBJECT_WORDS + F_DEFINITION];
        }
    } else if (policy_may_context(h[H_PC], mode, accept, order, damage)) {
        if (h[H_CHOICE_SUBJECT] != frame[FR_SOURCE] ||
            h[H_CHOICE_SUBJECT_INCARNATION] != frame[FR_INCARNATION]) {
            policy_fault(meta, 9002);
            return;
        }
        if (order >= 0) {
            int active = h[H_ACTIVE], accepted = h[H_VALUE];
            if (active < 0 || active >= PLAYER_COUNT || player != (active + order) % PLAYER_COUNT ||
                accepted < 0 || accepted >= (1 << PLAYER_COUNT) || (!order && accepted) ||
                (order && (accepted & (1 << player)))) {
                policy_fault(meta, 9002);
                return;
            }
            extra12 = order;
            // Retained wheel mask uses APNAP positions; native value uses seats.
            extra13 = ((accepted >> active) & 1) | (((accepted >> (1 - active)) & 1) << 1);
        } else if (player != frame[FR_CONTROLLER]) {
            policy_fault(meta, 9002);
            return;
        }
        if (damage) {
            if (frame[FR_EVENT_DAMAGE_AMOUNT] <= 0) {
                policy_fault(meta, 9002);
                return;
            }
            extra12 = frame[FR_EVENT_DAMAGE_AMOUNT] - 1;
        }
    }
    if (!mode) {
        return;
    }
    int *offers = all_offers + game * POLICY_OFFERS * 3;
    int count = 0, staged_count = 0;
    if (!object || (search ? policy_single_search_optional(h[H_CHOICE_KIND])
                           : named_cost || policy_object_optional(h[H_CHOICE_FILTER]))) {
        if (count >= POLICY_OFFERS) {
            policy_fault(meta, 9008);
            return;
        }
        offers[count * 3] = PF_DECLINE;
        offers[count * 3 + 1] = offers[count * 3 + 2] = 0;
        ++count;
    }
    if (object) {
        for (int slot = 0; slot < slots; ++slot) {
            int lifetime = options[slot];
            record[PR_WORDS + FRAME_WORDS + slot] = lifetime;
            // Native OBJECT certifies slots 1..N. Slot zero may retain earlier
            // target-mode flags; lease it exactly without interpreting a card.
            if (!slot || !lifetime) {
                continue;
            }
            if (lifetime == (-2147483647 - 1)) {
                policy_fault(meta, 9002);
                return;
            }
            bool staged = policy_staged_resolution_kind(h[H_CHOICE_KIND]) && lifetime < 0;
            int physical = staged ? -lifetime : lifetime;
            if (physical <= 0 || objects[slot * OBJECT_WORDS + F_INCARNATION] != physical ||
                (search && (objects[slot * OBJECT_WORDS + F_ZONE] != Z_LIBRARY ||
                               objects[slot * OBJECT_WORDS + F_OWNER] != player ||
                               objects[slot * OBJECT_WORDS + F_TOKEN] != 0 ||
                               objects[slot * OBJECT_WORDS + F_SPELL_COPY] != 0))) {
                policy_fault(meta, 9002);
                return;
            }
            if (staged) {
                ++staged_count;
                continue;
            }
            if (count == POLICY_OFFERS) {
                policy_fault(meta, 9008);
                return;
            }
            if (count >= POLICY_OFFERS) {
                policy_fault(meta, 9008);
                return;
            }
            offers[count * 3] = PF_SELECT;
            offers[count * 3 + 1] = slot;
            offers[count * 3 + 2] = lifetime;
            ++count;
        }
    } else {
        if (count >= POLICY_OFFERS) {
            policy_fault(meta, 9008);
            return;
        }
        offers[count * 3] = accept;
        offers[count * 3 + 1] = offers[count * 3 + 2] = 0;
        ++count;
    }
    if (policy_staged_resolution_kind(h[H_CHOICE_KIND]) && staged_count != h[H_CHOICE_ANSWER]) {
        policy_fault(meta, 9002);
        return;
    }
    if (!count) {
        policy_fault(meta, 9005);
        return;
    }
    policy_resolution_envelope(h, record);
    for (int word = 0; word < FRAME_WORDS; ++word) {
        record[PR_WORDS + word] = frame[word];
    }
    record[PR_ACCEPT_FAMILY] = accept;
    record[PR_EXTRA12] = extra12;
    record[PR_EXTRA13] = extra13;
    meta[PM_MODE] = mode;
    meta[PM_ACTOR] = player;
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

__device__ void policy_resolution_select(int *h, const int *objects, const int *stack,
    const int *options, int *meta, const int *record, const int *handle, int *command, int slots) {
    if (!policy_resolution_identity(h, objects, stack, options, record, slots)) {
        policy_fault(meta, 9002);
        return;
    }
    int family = handle[2], slot = handle[3], lifetime = handle[4];
    bool copy = record[PR_KIND] == CHOICE_KIND_SPELL_COPY_TARGET;
    bool search = policy_single_search_kind(record[PR_KIND]);
    bool object = record[PR_KIND] == CHOICE_KIND_OBJECT || search ||
                  policy_named_cost_kind(record[PR_KIND]) || copy;
    bool decline = family == PF_DECLINE && !slot && !lifetime &&
                   (!object || (search ? policy_single_search_optional(record[PR_KIND])
                                       : policy_named_cost_kind(record[PR_KIND]) ||
                                             policy_object_optional(record[PR_FILTER])));
    bool select = object ? family == PF_SELECT && slot > 0 && slot < slots && options[slot] > 0 &&
                               options[slot] == lifetime
                         : family == record[PR_ACCEPT_FAMILY] && !slot && !lifetime;
    if (copy) {
        select =
            policy_copy_target_selected(h, objects, stack, options, family, slot, lifetime, slots);
        decline = false;
    }
    if (!decline && !select) {
        policy_fault(meta, 9002);
        return;
    }
    for (int word = 0; word < COMMAND_WORDS; ++word) {
        command[word] = 0;
    }
    if (object) {
        command[0] = CMD_CHOOSE_OBJECT;
        command[OBJECT_CHOICE_CMD_SLOT] = slot;
        command[OBJECT_CHOICE_CMD_INCARNATION] = lifetime;
        command[OBJECT_CHOICE_CMD_PLAYER] = record[PR_PLAYER];
        command[OBJECT_CHOICE_CMD_REQUEST] = record[PR_REQUEST];
    } else {
        command[0] = CMD_CHOOSE_RESOLUTION;
        command[RESOLUTION_CHOICE_CMD_VALUE] = select ? 1 : 0;
        command[RESOLUTION_CHOICE_CMD_PLAYER] = record[PR_PLAYER];
        command[RESOLUTION_CHOICE_CMD_REQUEST] = record[PR_REQUEST];
    }
    h[H_COMMAND] = 0;
    h[H_COMMAND_COUNT] = 1;
    meta[PM_STATUS] = 0;
    meta[PM_OFFER_COUNT] = 0;
    ++meta[PM_REQUEST];
    ++meta[PM_SEMANTIC_DECISIONS];
    ++meta[PM_COMPONENTS];
}
