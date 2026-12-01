// Typed per-game resolution envelope. A provider supplies an answer, never
// legality or a rule mutation. Request IDs survive consumption to reject replay.
__device__ bool begin_resolution_choice(const ActionState &state, int kind, int player, int frame,
    int subject = 0, int incarnation = 0) {
    int *header = state.header;
    if (player < 0 || player >= PLAYER_COUNT || header[H_CHOICE_KIND]) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    if (header[H_CHOICE_REQUEST] == 2147483647) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    header[H_CHOICE_KIND] = kind;
    header[H_CHOICE_PLAYER] = player;
    header[H_CHOICE_FRAME] = frame;
    header[H_CHOICE_SUBJECT] = subject;
    header[H_CHOICE_SUBJECT_INCARNATION] = incarnation;
    header[H_CHOICE_ANSWER] = -1;
    ++header[H_CHOICE_REQUEST];
    header[H_MODE] = M_OBJECT_CHOICE;
    return true;
}

__device__ bool resolution_choice_identity(const ActionState &state, int player, int request) {
    const int *header = state.header;
    return player == header[H_CHOICE_PLAYER] && request == header[H_CHOICE_REQUEST] &&
           header[H_STACK_COUNT] > 0 &&
           state.stack[(header[H_STACK_COUNT] - 1) * FRAME_WORDS + FR_INSTANCE] ==
               header[H_CHOICE_FRAME];
}

__device__ void finish_resolution_choice(int *header) {
    header[H_CHOICE_KIND] = 0;
    header[H_CHOICE_SUBJECT] = header[H_CHOICE_SUBJECT_INCARNATION] = 0;
    header[H_CHOICE_ANSWER] = -1;
}

// Pure ordinary-command preflight, shared by pending-domain certification.
// The live subject is required for placement; life payment owns only its frame,
// so an independently resolving trigger may outlive its printed source.
__device__ int preflight_resolution_scalar_answer(const ActionState &state, const int *command) {
    const int *header = state.header;
    int kind = header[H_CHOICE_KIND];
    if ((kind != CHOICE_KIND_OPTIONAL_LIFE_PAYMENT && kind != CHOICE_KIND_LIBRARY_PLACEMENT) ||
        command[C_KIND] != CMD_CHOOSE_RESOLUTION || header[H_STACK_COUNT] <= 0 ||
        header[H_STACK_COUNT] > QUEUE || header[H_CHOICE_PLAYER] < 0 ||
        header[H_CHOICE_PLAYER] >= PLAYER_COUNT ||
        !resolution_choice_identity(
            state, command[RESOLUTION_CHOICE_CMD_PLAYER], command[RESOLUTION_CHOICE_CMD_REQUEST])) {
        return ERR_COMMAND;
    }
    int value = command[RESOLUTION_CHOICE_CMD_VALUE];
    int player = header[H_CHOICE_PLAYER];
    if (kind == CHOICE_KIND_OPTIONAL_LIFE_PAYMENT) {
        return !(header[H_LIFE_KNOWN] & (1 << player)) || value < 0 ||
                       (value && value > header[H_LIFE0 + player])
                   ? ERR_COMMAND
                   : 0;
    }
    if (value != LIBRARY_PLACEMENT_TOP && value != LIBRARY_PLACEMENT_BOTTOM) {
        return ERR_COMMAND;
    }
    int subject = header[H_CHOICE_SUBJECT];
    return !source_in_zone(state.objects, subject, header[H_CHOICE_SUBJECT_INCARNATION],
               state.slots, Z_BATTLEFIELD) ||
                   state.objects[subject * OBJECT_WORDS + F_OWNER] != player
               ? ERR_STALE
               : 0;
}

__device__ void apply_resolution_answer(const ActionState &state, const int *command) {
    int *header = state.header;
    if (header[H_CHOICE_KIND] == CHOICE_KIND_RESOLUTION_CAST ||
        header[H_CHOICE_KIND] == CHOICE_KIND_RESOLUTION_COPY_CAST) {
        if (command[C_KIND] != CMD_CHOOSE_RESOLUTION ||
            !resolution_choice_identity(state, command[RESOLUTION_CHOICE_CMD_PLAYER],
                command[RESOLUTION_CHOICE_CMD_REQUEST]) ||
            command[RESOLUTION_CHOICE_CMD_VALUE] != 0 ||
            (header[H_CHOICE_KIND] == CHOICE_KIND_RESOLUTION_CAST &&
                !source_in_zone(state.objects, header[H_CHOICE_SUBJECT],
                    header[H_CHOICE_SUBJECT_INCARNATION], state.slots, Z_EXILE))) {
            fail(header, ERR_COMMAND);
            return;
        }
        header[H_CHOICE_ANSWER] = 0;
        ++header[H_COMMAND];
        header[H_MODE] = M_RESOLVE;
        return;
    }
    if (header[H_CHOICE_KIND] == CHOICE_KIND_CREATURE_TYPE) {
        int value = command[RESOLUTION_CHOICE_CMD_VALUE];
        if (command[C_KIND] != CMD_CHOOSE_RESOLUTION ||
            !resolution_choice_identity(state, command[RESOLUTION_CHOICE_CMD_PLAYER],
                command[RESOLUTION_CHOICE_CMD_REQUEST]) ||
            value < CREATURE_TYPE_ID_FIRST ||
            value >= CREATURE_TYPE_ID_FIRST + CREATURE_TYPE_ID_COUNT) {
            fail(header, ERR_COMMAND);
            return;
        }
        const int *frame = state.stack + (header[H_STACK_COUNT] - 1) * FRAME_WORDS;
        if (frame[FR_SOURCE] != header[H_CHOICE_SUBJECT] ||
            frame[FR_INCARNATION] != header[H_CHOICE_SUBJECT_INCARNATION]) {
            fail(header, ERR_STALE);
            return;
        }
        header[H_CHOICE_ANSWER] = value;
        ++header[H_COMMAND];
        header[H_MODE] = M_RESOLVE;
        return;
    }
    if (header[H_CHOICE_KIND] == CHOICE_KIND_MAY) {
        if (command[C_KIND] != CMD_CHOOSE_RESOLUTION ||
            !resolution_choice_identity(state, command[RESOLUTION_CHOICE_CMD_PLAYER],
                command[RESOLUTION_CHOICE_CMD_REQUEST]) ||
            command[RESOLUTION_CHOICE_CMD_VALUE] < 0 || command[RESOLUTION_CHOICE_CMD_VALUE] > 1) {
            fail(header, ERR_COMMAND);
            return;
        }
        header[H_CHOICE_ANSWER] = command[RESOLUTION_CHOICE_CMD_VALUE];
        ++header[H_COMMAND];
        header[H_MODE] = M_RESOLVE;
        return;
    }
    int error = preflight_resolution_scalar_answer(state, command);
    if (error) {
        fail(header, error);
        return;
    }
    header[H_CHOICE_ANSWER] = command[RESOLUTION_CHOICE_CMD_VALUE];
    ++header[H_COMMAND];
    header[H_MODE] = M_RESOLVE;
}
