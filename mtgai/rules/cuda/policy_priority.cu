// Propose known own-hand or public exile lands. This is enumeration, never duplicated legality.
extern "C" __global__ void policy_priority_requests(const int *all_headers, const int *all_objects,
    const int *definitions, int definition_count, int *all_requests, int *all_players, int games,
    int slots) {
    int row = blockIdx.x * blockDim.x + threadIdx.x;
    if (row >= games * slots) {
        return;
    }
    int game = row / slots, slot = row % slots;
    const int *header = all_headers + game * HEADER_WORDS;
    const int *object = all_objects + (long long)row * OBJECT_WORDS;
    int *request = all_requests + row * ANNOUNCEMENT_WORDS;
    for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
        request[word] = 0;
    }
    int actor = header[H_PRIORITY];
    all_players[row] = actor;
    if (!slot || header[H_MODE] != M_PRIORITY || header[H_COMMAND] != header[H_COMMAND_COUNT] ||
        actor < 0 || actor >= PLAYER_COUNT ||
        !((object[F_ZONE] == Z_HAND && object[F_OWNER] == actor) || object[F_ZONE] == Z_EXILE) ||
        object[F_DEFINITION] <= 0) {
        return;
    }
    int index = policy_definition(definitions, definition_count, object[F_DEFINITION]);
    if (index < 0 || definitions[index * CARD_WORDS + CARD_KIND] != CARD_KIND_LAND) {
        return;
    }
    request[ANN_KIND] = ANN_KIND_PLAY_LAND;
    request[ANN_SLOT] = slot;
    request[ANN_INCARNATION] = object[F_INCARNATION];
    request[ANN_MANA_CHOICE] = -1;
}

extern "C" __global__ void policy_priority_menu(const int *all_headers, const int *all_requests,
    const int *all_outcomes, int *all_meta, int *all_offers, int games, int slots) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    const int *header = all_headers + game * HEADER_WORDS;
    int *meta = all_meta + game * PM_WORDS;
    if (header[H_MODE] != M_PRIORITY || header[H_COMMAND] != header[H_COMMAND_COUNT] ||
        meta[PM_ERROR] || meta[PM_KIND] || policy_announcement_choice_mode(meta[PM_MODE])) {
        return;
    }
    int actor = header[H_PRIORITY];
    if (actor < 0 || actor >= PLAYER_COUNT) {
        policy_fault(meta, 9004);
        return;
    }
    if (meta[PM_MODE] == PMODE_PRIORITY && meta[PM_STATUS] == 1 &&
        meta[PM_BOUNDARY_STEPS] == header[H_STEPS] && meta[PM_ACTOR] == actor) {
        return;
    }
    int *offers = all_offers + game * POLICY_OFFERS * 3;
    offers[0] = PF_PASS;
    offers[1] = offers[2] = 0;
    int count = 1;
    for (int slot = 1; slot < slots; ++slot) {
        const int *request = all_requests + (game * slots + slot) * ANNOUNCEMENT_WORDS;
        const int *outcome = all_outcomes + (game * slots + slot) * 3;
        if (request[ANN_KIND] != ANN_KIND_PLAY_LAND) {
            continue;
        }
        // Entry choices are legal admissions whose ordinary command consumer
        // suspends entry. They are not accepted complete transactions.
        bool entry_choice = !outcome[1] && outcome[2] == M_OBJECT_CHOICE;
        if (outcome[0] || entry_choice) {
            if (count >= POLICY_OFFERS) {
                policy_fault(meta, 9008);
                return;
            }
            offers[count * 3] = PF_LAND;
            offers[count * 3 + 1] = slot;
            offers[count * 3 + 2] = 0;
            ++count;
        } else if (outcome[1] != ERR_COMMAND && outcome[1] != 0) {
            policy_fault(meta, 9007);
            return;
        }
    }
    meta[PM_MODE] = PMODE_PRIORITY;
    meta[PM_ACTOR] = actor;
    meta[PM_STATUS] = 1;
    meta[PM_OFFER_COUNT] = count;
    meta[PM_TURN] = header[H_TURN];
    meta[PM_STEP] = header[H_TURN_STEP];
    meta[PM_BOUNDARY_STEPS] = header[H_STEPS];
    ++meta[PM_REQUEST];
    ++meta[PM_DECISION_ID];
}

__device__ void policy_priority_select(int *header, int *meta, const int *handle,
    const int *requests, int *announcements, int *command, int slots) {
    int family = handle[2];
    if (family == PF_PASS) {
        command[0] = CMD_PASS;
        command[1] = meta[PM_ACTOR];
        command[2] = command[3] = command[4] = 0;
    } else if (family == PF_LAND && handle[3] > 0 && handle[3] < slots) {
        const int *request = requests + handle[3] * ANNOUNCEMENT_WORDS;
        for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
            announcements[word] = request[word];
        }
        header[H_ANNOUNCEMENT_COUNT] = 1;
        command[0] = CMD_ANNOUNCE;
        command[1] = 0;
        command[2] = meta[PM_ACTOR];
        command[3] = command[4] = 0;
    } else {
        policy_fault(meta, 9001);
        return;
    }
    header[H_COMMAND] = 0;
    header[H_COMMAND_COUNT] = 1;
    meta[PM_STATUS] = 0;
    meta[PM_OFFER_COUNT] = 0;
    ++meta[PM_REQUEST];
    ++meta[PM_SEMANTIC_DECISIONS];
}
