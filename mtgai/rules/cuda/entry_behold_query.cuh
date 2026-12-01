// Derived complete witness domain for the current pre-entry envelope. The
// ordinary answer retains sole authority for disclosure, events and entry.
// These two called services read only the fields explicitly bound below; no
// SourceInfoState is reachable and only this local diagnostic header can fail.
extern "C" __global__ void rules_policy_entry_behold_query(const int *all_headers, int *all_objects,
    int *all_stats, int *all_turn_objects, const int *all_stack, const int *definitions,
    int definition_count, int *all_domains, int games, int slots) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    int *domain = all_domains + game * (EB_WORDS + slots * EW_WORDS);
    for (int word = 0; word < EB_WORDS + slots * EW_WORDS; ++word) {
        domain[word] = 0;
    }
    const int *live = all_headers + game * HEADER_WORDS;
    bool aura = live[H_CHOICE_KIND] == CHOICE_KIND_OBJECT &&
                live[H_CHOICE_FILTER] == OBJECT_CHOICE_FILTER_EFFECTIVE_AURA_ENTRY_HOST;
    if (live[H_MODE] != M_OBJECT_CHOICE ||
        (live[H_CHOICE_KIND] != CHOICE_KIND_ENTRY_BEHOLD && !aura) ||
        live[H_COMMAND] != live[H_COMMAND_COUNT]) {
        return;
    }
    domain[EB_KIND] = live[H_CHOICE_KIND];
    int player = live[H_CHOICE_PLAYER], source = live[H_CHOICE_SUBJECT];
    if (live[H_ERROR] || player < 0 || player >= PLAYER_COUNT || source <= 0 || source >= slots ||
        live[H_CHOICE_REQUEST] <= 0 || live[H_CHOICE_ANSWER] != -1 || live[H_CHOICE_SLOT] ||
        live[H_CHOICE_INCARNATION] || live[H_STACK_COUNT] < 0 || live[H_STACK_COUNT] > QUEUE) {
        domain[EB_ERROR] = live[H_ERROR] ? live[H_ERROR] : ERR_STALE;
        return;
    }
    if (live[H_VIEWER] >= 0 && live[H_VIEWER] != player) {
        domain[EB_ERROR] = ERR_UNSUPPORTED;
        return;
    }
    int header[HEADER_WORDS];
    for (int word = 0; word < HEADER_WORDS; ++word) {
        header[word] = live[word];
    }
    ActionState actions = {};
    actions.header = header;
    actions.objects = all_objects + (long long)game * slots * OBJECT_WORDS;
    actions.stats = all_stats + (long long)game * slots * STAT_WORDS;
    actions.turn_objects = all_turn_objects + (long long)game * slots * TURN_OBJECT_WORDS;
    actions.definitions = definitions;
    actions.definition_count = definition_count;
    actions.slots = slots;
    actions.stack = const_cast<int *>(all_stack + game * QUEUE * FRAME_WORDS);
    const int *object = actions.objects + source * OBJECT_WORDS;
    if (object[F_INCARNATION] != live[H_CHOICE_SUBJECT_INCARNATION] ||
        (live[H_CHOICE_FRAME] &&
            (!live[H_STACK_COUNT] ||
                all_stack[(game * QUEUE + live[H_STACK_COUNT] - 1) * FRAME_WORDS + FR_INSTANCE] !=
                    live[H_CHOICE_FRAME]))) {
        domain[EB_ERROR] = ERR_STALE;
        return;
    }
    if (aura) {
        if (!pending_effective_aura_entry(actions)) {
            domain[EB_ERROR] = ERR_STALE;
            return;
        }
        domain[EB_SOURCE_DEFINITION] = object[F_DEFINITION];
        domain[EB_SOURCE_CONTROLLER] = object[F_CONTROLLER];
        domain[EB_SUBTYPE] = live[H_CHOICE_DEFINITION];
        for (int slot = 1; slot < slots; ++slot) {
            int accepted = enchant_host_legal(
                actions.objects, actions.stats, slots, 0, slot, live[H_CHOICE_DEFINITION]);
            if (accepted < 0) {
                domain[EB_ERROR] = accepted == -1 ? ERR_UNKNOWN : ERR_UNSUPPORTED;
                return;
            }
            if (accepted) {
                int *row = domain + EB_WORDS + slot * EW_WORDS;
                row[EW_ACCEPTED] = 1;
                row[EW_INCARNATION] = actions.objects[slot * OBJECT_WORDS + F_INCARNATION];
                row[EW_DEFINITION] = actions.objects[slot * OBJECT_WORDS + F_DEFINITION];
            }
        }
        return;
    }
    // The producer captures the actual prepared face, including a created
    // token whose physical slot is still VOID. No future object is fabricated.
    int face_error = 0;
    const int *definition = pending_entry_behold_definition(actions, face_error, nullptr, nullptr);
    if (!definition || definition[CARD_ENTRY_POLICY] != ENTRY_POLICY_TAPPED_UNLESS_BEHOLD ||
        definition[CARD_BEHOLD_SUBTYPE] <= 0) {
        domain[EB_ERROR] = face_error ? face_error : ERR_UNSUPPORTED;
        return;
    }
    domain[EB_SOURCE_DEFINITION] = definition[CARD_DEFINITION];
    domain[EB_SOURCE_CONTROLLER] = object[F_CONTROLLER];
    domain[EB_SUBTYPE] = definition[CARD_BEHOLD_SUBTYPE];
    // Decline is a native branch even with no eligible witness. A relevant
    // unknown still prevents publishing a falsely complete decline-only menu.
    domain[EB_DECLINE] = 1;
    domain[EB_WORDS + EW_ACCEPTED] = 1;
    for (int slot = 1; slot < slots; ++slot) {
        const int *candidate = actions.objects + slot * OBJECT_WORDS;
        int zone = candidate[F_ZONE];
        if (zone >= 0 && zone != Z_BATTLEFIELD && zone != Z_HAND) {
            continue;
        }
        if ((zone == Z_BATTLEFIELD && candidate[F_CONTROLLER] >= 0 &&
                candidate[F_CONTROLLER] != player) ||
            (zone == Z_HAND && candidate[F_OWNER] >= 0 && candidate[F_OWNER] != player)) {
            continue;
        }
        if (zone < 0 || (zone == Z_BATTLEFIELD && candidate[F_CONTROLLER] < 0) ||
            (zone == Z_HAND && candidate[F_OWNER] < 0) || candidate[F_INCARNATION] < 0) {
            domain[EB_ERROR] = ERR_UNKNOWN;
            return;
        }
        header[H_ERROR] = 0;
        header[H_MODE] = live[H_MODE];
        int events = 0;
        int disclosed = zone == Z_HAND ? candidate[F_DEFINITION] : 0;
        bool accepted = validate_behold_witness(actions, definition[CARD_BEHOLD_SUBTYPE], slot,
            candidate[F_INCARNATION], disclosed, player, events);
        if (!accepted) {
            if (header[H_ERROR] != ERR_COMMAND) {
                domain[EB_ERROR] = header[H_ERROR] ? header[H_ERROR] : ERR_UNKNOWN;
                return;
            }
            continue;
        }
        int *row = domain + EB_WORDS + slot * EW_WORDS;
        row[EW_ACCEPTED] = 1;
        row[EW_INCARNATION] = candidate[F_INCARNATION];
        row[EW_DEFINITION] = disclosed;
    }
}
