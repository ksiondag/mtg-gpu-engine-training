// Count only pre-entry current battlefield lands controlled by this player.
// Two definite witnesses settle the lower bound despite any other unknown facts.
__device__ int entry_unless_controller_two_other_lands(const ActionState &state, int controller) {
    if (controller < 0 || controller >= PLAYER_COUNT) {
        return -2;
    }
    int lands = 0;
    bool unknown = false;
    for (int slot = 1; slot < state.slots; ++slot) {
        const int *object = state.objects + slot * OBJECT_WORDS;
        if (object[F_ZONE] >= 0 && object[F_ZONE] != Z_BATTLEFIELD) {
            continue;
        }
        int current_controller = object[F_CONTROLLER];
        if (current_controller >= 0 && current_controller < PLAYER_COUNT &&
            current_controller != controller) {
            continue;
        }
        const int *stats = state.stats + slot * STAT_WORDS;
        int types = stats[STAT_INCARNATION] == object[F_INCARNATION] ? stats[STAT_TYPES] : -1;
        if (types >= 0 && !(types & TYPE_LAND)) {
            continue;
        }
        if (object[F_ZONE] == Z_BATTLEFIELD && current_controller == controller && types >= 0) {
            if (++lands >= 2) {
                return 0;
            }
        } else {
            unknown = true;
        }
    }
    return unknown ? -1 : 1;
}

// Tapped-only entry predicates: 1 proves tapped, 0 proves no requirement,
// -1 is relevant unknown information, -2 is an invalid admitted rule.
__device__ int self_entry_tapped(const ActionState &state, const int *definition, int controller) {
    if (definition[CARD_ENTRY_POLICY] == ENTRY_POLICY_ORDINARY) {
        return 0;
    }
    if (definition[CARD_ENTRY_POLICY] == ENTRY_POLICY_TAPPED_UNLESS_BEHOLD) {
        if (state.header[H_CHOICE_KIND] != CHOICE_KIND_ENTRY_BEHOLD ||
            state.header[H_CHOICE_ANSWER] < 0) {
            return -1;
        }
        return !state.header[H_CHOICE_ANSWER];
    }
    if (definition[CARD_ENTRY_POLICY] == ENTRY_POLICY_TAPPED) {
        return 1;
    }
    if (definition[CARD_ENTRY_POLICY] == ENTRY_POLICY_TAPPED_UNLESS_CONTROLLER_TWO_OTHER_LANDS) {
        return entry_unless_controller_two_other_lands(state, controller);
    }
    if (definition[CARD_ENTRY_POLICY] != ENTRY_POLICY_TAPPED_UNLESS_CONTROLLER_PLANESWALKER ||
        controller < 0 || controller >= PLAYER_COUNT) {
        return -2;
    }
    return controller_lacks_permanent_type(
        state.objects, state.stats, state.slots, controller, TYPE_PLANESWALKER);
}

// Only pre-existing active subscriptions supply global entry replacements.
// A controller is irrelevant to this global rule; no controller knowledge is read.
__device__ int static_entry_tapped(const ActionState &state, const int *definition) {
    bool unknown = false;
    for (int index = 0; index < state.header[H_SUBSCRIPTION_COUNT]; ++index) {
        const int *rule = state.subscriptions + index * SUB_WORDS;
        if (rule[SUB_STATIC_RULE] != STATIC_TYPES_ENTER_TAPPED || rule[SUB_ENABLED] == 0 ||
            rule[SUB_ACTIVE] == 0) {
            continue;
        }
        int types = rule[SUB_STATIC_VALUE];
        if (types <= 0 || (types & ~(TYPE_ARTIFACT | TYPE_LAND))) {
            return -2;
        }
        if (definition[CARD_TYPES] >= 0 && !(definition[CARD_TYPES] & types)) {
            continue;
        }
        int slot = rule[SUB_SOURCE];
        if (slot <= 0 || slot >= state.slots) {
            return -2;
        }
        const int *source = state.objects + slot * OBJECT_WORDS;
        if ((source[F_ZONE] >= 0 && source[F_ZONE] != Z_BATTLEFIELD) ||
            (source[F_INCARNATION] >= 0 && rule[SUB_INCARNATION] >= 0 &&
                source[F_INCARNATION] != rule[SUB_INCARNATION]) ||
            (source[F_DEFINITION] >= 0 && source[F_DEFINITION] != rule[SUB_DEFINITION]) ||
            ability_loss_timestamp(state.source_info->effects, state.objects, state.subscriptions,
                state.header[H_SUBSCRIPTION_COUNT], slot, state.slots)) {
            continue;
        }
        if (definition[CARD_TYPES] < 0 || source[F_ZONE] < 0 || source[F_INCARNATION] < 0 ||
            rule[SUB_INCARNATION] < 0 || source[F_DEFINITION] < 0 || rule[SUB_ENABLED] < 0 ||
            rule[SUB_ACTIVE] < 0) {
            unknown = true;
            continue;
        }
        return 1;
    }
    return unknown ? -1 : 0;
}

// Evaluate before movement/events and carry one transient result into entry.
// These predicates only require tapped entry, so any known proof settles it.
__device__ bool determine_entry_tapped(
    const ActionState &state, const int *definition, int controller, int &tapped) {
    int own = self_entry_tapped(state, definition, controller);
    int global = static_entry_tapped(state, definition);
    if (own == -2 || global == -2) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    if (own == 1 || global == 1) {
        tapped = 1;
        return true;
    }
    if (own < 0 || global < 0) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    tapped = 0;
    return true;
}
