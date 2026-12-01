// Sole-consumer read-only resolution facts. Native outside predicates remain
// the authority for format, real-card membership and canonical names.
__device__ bool policy_outside_kind(int kind) {
    return kind == CHOICE_KIND_OUTSIDE_MAY || kind == CHOICE_KIND_OUTSIDE_PAIR ||
           kind == CHOICE_KIND_OUTSIDE_PICK;
}

__device__ int policy_outside_query(const ActionState &state, int *domain, int program_count) {
    const int *h = state.header;
    int kind = h[H_CHOICE_KIND], pc = h[H_PC];
    const int *frame = state.stack + (h[H_STACK_COUNT] - 1) * FRAME_WORDS;
    int controller = frame[FR_CONTROLLER], player = h[H_CHOICE_PLAYER];
    bool may = kind == CHOICE_KIND_OUTSIDE_MAY, pick = kind == CHOICE_KIND_OUTSIDE_PICK;
    int opcode = may    ? OP_MAY_REVEAL_OUTSIDE_DISTINCT_PAIR
                 : pick ? OP_OPPONENT_CHOOSE_REVEALED_TO_HAND
                        : OP_REVEAL_OUTSIDE_DISTINCT_PAIR;
    if (pc < 0 || pc >= program_count || state.programs[pc * PROGRAM_WORDS + P_OPCODE] != opcode ||
        controller < 0 || controller >= PLAYER_COUNT || frame[FR_INSTANCE] != h[H_CHOICE_FRAME] ||
        player != (pick ? 1 - controller : controller) || h[H_CHOICE_REQUEST] <= 0 ||
        h[H_CHOICE_ANSWER] != -1 || (!may && (h[H_CHOICE_SLOT] || h[H_CHOICE_INCARNATION]))) {
        return ERR_STALE;
    }
    domain[OUTSIDE_DOMAIN_OWNER] = controller;
    domain[OUTSIDE_DOMAIN_FIRST] = h[H_CHOICE_SUBJECT];
    domain[OUTSIDE_DOMAIN_FIRST_INCARNATION] = h[H_CHOICE_SUBJECT_INCARNATION];
    if (may) {
        if (h[H_CHOICE_SUBJECT] != frame[FR_SOURCE] ||
            h[H_CHOICE_SUBJECT_INCARNATION] != frame[FR_INCARNATION]) {
            return ERR_STALE;
        }
        int available = outside_pair_available(state, controller);
        if (available < 0) {
            return ERR_UNKNOWN;
        }
        if (available != h[H_CHOICE_FILTER]) {
            return ERR_STALE;
        }
        // Known witnesses prove YES even in an incomplete pool. Unknown
        // existence cannot be replaced with a forced DECLINE policy.
        domain[OUTSIDE_DOMAIN_MASK] = available ? 3 : 1;
        return 0;
    }
    if (state.choice_options[0]) {
        return ERR_STALE;
    }
    int first = h[H_CHOICE_SUBJECT];
    if (pick && (first || h[H_CHOICE_SUBJECT_INCARNATION])) {
        return ERR_STALE;
    }
    if (!pick) {
        if (!(h[H_OUTSIDE_COMPLETE] & (1 << controller))) {
            return ERR_UNKNOWN;
        }
        if (first && (outside_card_member(state, first, controller) != 1 ||
                         state.objects[first * OBJECT_WORDS + F_INCARNATION] !=
                             h[H_CHOICE_SUBJECT_INCARNATION])) {
            return ERR_STALE;
        }
        if (!first && h[H_CHOICE_SUBJECT_INCARNATION]) {
            return ERR_STALE;
        }
        int count = 0;
        for (int slot = 1; slot < state.slots; ++slot) {
            int member = outside_card_member(state, slot, controller);
            if (member < 0) {
                return ERR_UNKNOWN;
            }
            bool eligible = member == 1 && (!first || outside_card_name(state, slot) !=
                                                          outside_card_name(state, first));
            int expected = eligible ? state.objects[slot * OBJECT_WORDS + F_INCARNATION] : 0;
            if (state.choice_options[slot] != expected) {
                return ERR_STALE;
            }
            count += eligible;
        }
        if (!count || (!first && outside_pair_available(state, controller) != 1)) {
            return ERR_STALE;
        }
        domain[OUTSIDE_DOMAIN_MASK] = count;
        return 0;
    }
    const int *receipt = nullptr;
    for (int index = 0; index < EFFECTS; ++index) {
        const int *row = state.effects + index * EFFECT_WORDS;
        if (row[FX_ACTIVE] && row[FX_KIND] == FX_KIND_OUTSIDE_REVEALED_PAIR &&
            row[FX_POWER] == frame[FR_INSTANCE]) {
            if (receipt) {
                return ERR_STALE;
            }
            receipt = row;
        }
    }
    if (!receipt || receipt[FX_TARGET] == receipt[FX_TOUGHNESS]) {
        return ERR_STALE;
    }
    int pair[2] = {receipt[FX_TARGET], receipt[FX_TOUGHNESS]};
    int lifetimes[2] = {receipt[FX_INCARNATION], receipt[FX_KEYWORDS]};
    for (int index = 0; index < 2; ++index) {
        int slot = pair[index];
        if (outside_card_member(state, slot, controller) != 1 ||
            state.objects[slot * OBJECT_WORDS + F_INCARNATION] != lifetimes[index] ||
            state.turn_objects[slot * TURN_OBJECT_WORDS + TO_CARD_PUBLIC_LIFETIME] !=
                lifetimes[index]) {
            return ERR_STALE;
        }
    }
    if (outside_card_name(state, pair[0]) == outside_card_name(state, pair[1])) {
        return ERR_STALE;
    }
    for (int slot = 0; slot < state.slots; ++slot) {
        int expected = slot == pair[0] ? lifetimes[0] : slot == pair[1] ? lifetimes[1] : 0;
        if (state.choice_options[slot] != expected) {
            return ERR_STALE;
        }
    }
    domain[OUTSIDE_DOMAIN_MASK] = 2;
    return 0;
}
