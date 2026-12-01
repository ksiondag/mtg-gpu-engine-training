// Player rules have their own duration; source identity is irrelevant.
__device__ bool player_legend_exempt(const ActionState &state, int player) {
    for (int index = 0; index < EFFECTS; ++index) {
        const int *row = state.effects + index * EFFECT_WORDS;
        if (row[FX_ACTIVE] && row[FX_KIND] == FX_KIND_PLAYER_LEGEND_EXEMPT &&
            row[FX_TARGET] == -(player + 2) && row[FX_TURN] == state.header[H_TURN]) {
            return true;
        }
    }
    return false;
}

// Current copiable name and legendary supertype are separate characteristics.
// Partial roots do not assert unknown supertypes. Known printed unchanged faces
// supply the same fallback already used by current spell/target information.
__device__ bool known_legendary(const ActionState &state, int slot) {
    const int *object = state.objects + slot * OBJECT_WORDS;
    if (object[F_ZONE] != Z_BATTLEFIELD) {
        return false;
    }
    const int *stats = state.stats + slot * STAT_WORDS;
    const int *face = card_definition(state, object[F_DEFINITION]);
    int legendary = stats[STAT_INCARNATION] == object[F_INCARNATION] ? stats[STAT_LEGENDARY] : -1;
    if (legendary < 0 && face && object[F_DEFINITION] == object[F_PRINTED_DEFINITION]) {
        legendary = face[CARD_LEGENDARY];
    }
    return legendary == 1;
}

// The current public copiable identity can be known without an admitted effect.
// Unknown names remain unknown; slot numbers and different GRPs are not names.
__device__ int legendary_name(const ActionState &state, int slot) {
    if (!known_legendary(state, slot)) {
        return 0;
    }
    int definition = state.objects[slot * OBJECT_WORDS + F_DEFINITION];
    const int *face = card_definition(state, definition);
    if (face && face[CARD_NAME_KEY] > 0) {
        return face[CARD_NAME_KEY];
    }
    int low = 0, high = state.search_definition_count;
    while (low < high) {
        int middle = low + (high - low) / 2;
        if (state.search_definitions[middle * SEARCH_DEFINITION_WORDS + SEARCH_DEF_DEFINITION] <
            definition) {
            low = middle + 1;
        } else {
            high = middle;
        }
    }
    if (low < state.search_definition_count &&
        state.search_definitions[low * SEARCH_DEFINITION_WORDS + SEARCH_DEF_DEFINITION] ==
            definition) {
        int key = state.search_definitions[low * SEARCH_DEFINITION_WORDS + SEARCH_DEF_NAME_KEY];
        return key > 0 ? key : -1;
    }
    return -1;
}

// A pair requires name/controller knowledge only if neither known difference
// already proves the legend rule irrelevant. -1 is a genuinely possible unknown
// conflict, zero a proven nonconflict, one a fully known same-name/controller pair.
__device__ int legend_pair(const ActionState &state, int left, int right) {
    if (!known_legendary(state, left) || !known_legendary(state, right)) {
        return 0;
    }
    const int *a = state.objects + left * OBJECT_WORDS;
    const int *b = state.objects + right * OBJECT_WORDS;
    const bool a_controller = a[F_CONTROLLER] >= 0 && a[F_CONTROLLER] < PLAYER_COUNT;
    const bool b_controller = b[F_CONTROLLER] >= 0 && b[F_CONTROLLER] < PLAYER_COUNT;
    if (a_controller && b_controller && a[F_CONTROLLER] != b[F_CONTROLLER]) {
        return 0;
    }
    if (a_controller && b_controller && a[F_CONTROLLER] == b[F_CONTROLLER] &&
        player_legend_exempt(state, a[F_CONTROLLER])) {
        return 0;
    }
    int a_name = legendary_name(state, left), b_name = legendary_name(state, right);
    if (a_name > 0 && b_name > 0 && a_name != b_name) {
        return 0;
    }
    if (!a_controller || !b_controller || a_name <= 0 || b_name <= 0 || a[F_INCARNATION] <= 0 ||
        b[F_INCARNATION] <= 0 || a[F_INCARNATION] == 2147483647 || b[F_INCARNATION] == 2147483647) {
        return -1;
    }
    return 1;
}

// Collect every required keep choice before any simultaneous SBA departure.
// The retained marker is a lifetime answer, not a permanent survival grant.
__device__ bool prepare_legend_state_actions(const ActionState &state) {
    int *header = state.header;
    if (!header[H_LEGEND_SBA_ACTIVE]) {
        for (int slot = 1; slot < state.slots; ++slot) {
            state.turn_objects[slot * TURN_OBJECT_WORDS + TO_LEGEND_KEEP_LIFETIME] = 0;
        }
        header[H_LEGEND_SBA_ACTIVE] = 1;
    }
    for (int left = 1; left < state.slots; ++left) {
        if (!known_legendary(state, left)) {
            continue;
        }
        for (int right = left + 1; right < state.slots; ++right) {
            if (legend_pair(state, left, right) < 0) {
                fail(header, ERR_UNKNOWN);
                return false;
            }
        }
    }
    for (int offset = 0; offset < PLAYER_COUNT; ++offset) {
        int player = (header[H_ACTIVE] + offset) % PLAYER_COUNT;
        if (player_legend_exempt(state, player)) {
            continue;
        }
        for (int first = 1; first < state.slots; ++first) {
            int name = legendary_name(state, first);
            // Any remaining unknown name/controller was proven irrelevant by
            // the pair pass above. It cannot be a member of a real conflict.
            if (name <= 0 || state.objects[first * OBJECT_WORDS + F_CONTROLLER] != player) {
                continue;
            }
            bool seen = false;
            for (int earlier = 1; earlier < first; ++earlier) {
                seen |= state.objects[earlier * OBJECT_WORDS + F_CONTROLLER] == player &&
                        legendary_name(state, earlier) == name;
            }
            if (seen) {
                continue;
            }
            int count = 0, kept = 0;
            for (int slot = first; slot < state.slots; ++slot) {
                int key = legendary_name(state, slot);
                bool member =
                    key == name && state.objects[slot * OBJECT_WORDS + F_CONTROLLER] == player;
                if (!member) {
                    continue;
                }
                ++count;
                if (state.turn_objects[slot * TURN_OBJECT_WORDS + TO_LEGEND_KEEP_LIFETIME] ==
                    state.objects[slot * OBJECT_WORDS + F_INCARNATION] + 1) {
                    if (kept) {
                        fail(header, ERR_PROGRAM);
                        return false;
                    }
                    kept = slot;
                }
            }
            if (count < 2) {
                continue;
            }
            if (!kept) {
                for (int slot = 0; slot < state.slots; ++slot) {
                    state.choice_options[slot] =
                        slot && legendary_name(state, slot) == name &&
                                state.objects[slot * OBJECT_WORDS + F_CONTROLLER] == player
                            ? state.objects[slot * OBJECT_WORDS + F_INCARNATION]
                            : 0;
                }
                if (!begin_resolution_choice(state, CHOICE_KIND_LEGEND_KEEP, player, 0, first,
                        state.objects[first * OBJECT_WORDS + F_INCARNATION])) {
                    return false;
                }
                header[H_CHOICE_DEFINITION] = name;
                header[H_CHOICE_FILTER] = 0;
                return false;
            }
            for (int slot = first; slot < state.slots; ++slot) {
                if (slot != kept && state.objects[slot * OBJECT_WORDS + F_CONTROLLER] == player &&
                    legendary_name(state, slot) == name) {
                    state.stats[slot * STAT_WORDS + STAT_STATE_BASED_DEATH] = 1;
                }
            }
        }
    }
    return true;
}

__device__ void apply_legend_keep_choice(const ActionState &state, const int *command) {
    int *header = state.header;
    int slot = command[OBJECT_CHOICE_CMD_SLOT];
    if (command[C_KIND] != CMD_CHOOSE_OBJECT || header[H_CHOICE_KIND] != CHOICE_KIND_LEGEND_KEEP ||
        command[OBJECT_CHOICE_CMD_PLAYER] != header[H_CHOICE_PLAYER] ||
        command[OBJECT_CHOICE_CMD_REQUEST] != header[H_CHOICE_REQUEST] || header[H_CHOICE_FRAME] ||
        slot <= 0 || slot >= state.slots || !state.choice_options[slot] ||
        command[OBJECT_CHOICE_CMD_INCARNATION] != state.choice_options[slot] ||
        !live_source(state.objects, slot, state.choice_options[slot], state.slots) ||
        state.objects[slot * OBJECT_WORDS + F_CONTROLLER] != header[H_CHOICE_PLAYER] ||
        legendary_name(state, slot) != header[H_CHOICE_DEFINITION] ||
        !live_source(state.objects, header[H_CHOICE_SUBJECT], header[H_CHOICE_SUBJECT_INCARNATION],
            state.slots)) {
        fail(header, ERR_COMMAND);
        return;
    }
    state.turn_objects[slot * TURN_OBJECT_WORDS + TO_LEGEND_KEEP_LIFETIME] =
        state.objects[slot * OBJECT_WORDS + F_INCARNATION] + 1;
    finish_resolution_choice(header);
    ++header[H_COMMAND];
    header[H_MODE] = M_STABILIZE;
}
