// Typed R1/R2 payment windows. Only local diagnostic header words are writable;
// the shared consumer preflight remains the complete native payment authority.
__device__ bool pending_resolution_mana_payment(
    const ActionState &state, int &player, int &source, int &incarnation, int &instance) {
    const int *h = state.header;
    if (h[H_ERROR] || h[H_STACK_COUNT] <= 0 || h[H_STACK_COUNT] > QUEUE ||
        h[H_COMMAND] != h[H_COMMAND_COUNT]) {
        return false;
    }
    const int *frame = state.stack + (h[H_STACK_COUNT] - 1) * FRAME_WORDS;
    if (h[H_MODE] == M_OBJECT_CHOICE && h[H_CHOICE_KIND] == CHOICE_KIND_OPTIONAL_MANA_PAYMENT &&
        h[H_CHOICE_ANSWER] == -1 && h[H_CHOICE_REQUEST] > 0 && frame[FR_VALID] == 1 &&
        frame[FR_INSTANCE] == h[H_CHOICE_FRAME] && frame[FR_SOURCE] == h[H_CHOICE_SUBJECT] &&
        frame[FR_INCARNATION] == h[H_CHOICE_SUBJECT_INCARNATION] &&
        frame[FR_CONTROLLER] == h[H_CHOICE_PLAYER]) {
        player = h[H_CHOICE_PLAYER];
        source = frame[FR_SOURCE];
        incarnation = frame[FR_INCARNATION];
        instance = frame[FR_INSTANCE];
    } else if (h[H_MODE] == M_UNLESS_PAYMENT && h[H_STACK_COUNT] >= 2) {
        int index = related_stack_index(state);
        if (index < 0) {
            return false;
        }
        const int *original = state.stack + index * FRAME_WORDS;
        player = h[H_PAYMENT_PLAYER];
        source = original[FR_SOURCE];
        incarnation = original[FR_INCARNATION];
        instance = original[FR_INSTANCE];
    } else {
        return false;
    }
    return player >= 0 && player < PLAYER_COUNT && source > 0 && source < state.slots &&
           incarnation > 0 && instance > 0;
}

__device__ bool query_resolution_payment(const ActionState &state, const int *request,
    const int *command, const int *payments, int capacity, int &error, int &mode) {
    int header[HEADER_WORDS];
    for (int word = 0; word < HEADER_WORDS; ++word) {
        header[word] = state.header[word];
    }
    SourceInfoState information = *state.source_info;
    information.header = header;
    ActionState query = state;
    query.header = header;
    query.source_info = &information;
    int player = -1, source = 0, incarnation = 0, instance = 0;
    bool accepted = false;
    if (!pending_resolution_mana_payment(query, player, source, incarnation, instance)) {
        fail(header, ERR_COMMAND);
    } else if (header[H_MODE] == M_UNLESS_PAYMENT) {
        if (command[C_KIND] != CMD_PAY_UNLESS || command[UNLESS_CMD_REQUEST] < -1 ||
            command[UNLESS_CMD_REQUEST] > 0) {
            fail(header, ERR_COMMAND);
        } else {
            UnlessPaymentPlan plan = {};
            // Query rows use their own one-row input arena, never another offer's index.
            int prior = header[H_ANNOUNCEMENT_COUNT];
            header[H_ANNOUNCEMENT_COUNT] = 1;
            accepted = preflight_unless_payment(query, command, request, payments, capacity, plan);
            header[H_ANNOUNCEMENT_COUNT] = prior;
        }
    } else {
        const int *selected = nullptr;
        int events = 0;
        if (command[RESOLUTION_CHOICE_CMD_VALUE] < -1 || command[RESOLUTION_CHOICE_CMD_VALUE] > 0) {
            fail(header, ERR_COMMAND);
        } else {
            int prior = header[H_ANNOUNCEMENT_COUNT];
            header[H_ANNOUNCEMENT_COUNT] = 1;
            accepted = preflight_optional_mana_payment(
                query, command, request, payments, capacity, selected, events);
            header[H_ANNOUNCEMENT_COUNT] = prior;
        }
    }
    error = header[H_ERROR];
    mode = header[H_MODE];
    return accepted;
}

// summary: standard resource count/error/mode, followed by typed amount, actor,
// source/lifetime, native transaction, choice request and native command kind.
// context uses the existing33-word native ManaUseView consumption contract.
__device__ void query_resolution_payment_resources(const ActionState &state, int *requests,
    int *players, int *outcomes, int *facts, int *summary, int *context, int capacity) {
    for (int word = 0; word < 10; ++word) {
        summary[word] = 0;
    }
    for (int word = 0; word < 33; ++word) {
        context[word] = -1;
    }
    int player = -1, source = 0, incarnation = 0, instance = 0;
    if (!pending_resolution_mana_payment(state, player, source, incarnation, instance)) {
        summary[1] = ERR_COMMAND;
        summary[2] = state.header[H_MODE];
        return;
    }
    int amount = state.header[H_PAYMENT_AMOUNT];
    summary[3] = amount;
    summary[4] = player;
    summary[5] = source;
    summary[6] = incarnation;
    summary[7] = instance;
    summary[8] = state.header[H_CHOICE_REQUEST];
    summary[9] = state.header[H_MODE] == M_UNLESS_PAYMENT ? CMD_PAY_UNLESS : CMD_CHOOSE_RESOLUTION;
    int command[COMMAND_WORDS] = {summary[9], -1, player, summary[8], 0};
    int unused[ANNOUNCEMENT_WORDS] = {}, error = 0, mode = state.header[H_MODE];
    if (!query_resolution_payment(state, unused, command, nullptr, 0, error, mode)) {
        summary[1] = error ? error : ERR_UNKNOWN;
        summary[2] = mode;
        return;
    }
    if (amount < 0) {
        summary[2] = state.header[H_MODE];
        return;
    }
    query_resolution_resources_for_player(
        state, requests, players, outcomes, facts, summary, capacity, player);
    int header[HEADER_WORDS];
    for (int word = 0; word < HEADER_WORDS; ++word) {
        header[word] = state.header[word];
    }
    ActionState query = state;
    query.header = header;
    if (!capture_mana_consumption(query, player, ManaUseView(false, -1, -1), context)) {
        summary[1] = header[H_ERROR] ? header[H_ERROR] : ERR_UNKNOWN;
    }
}
