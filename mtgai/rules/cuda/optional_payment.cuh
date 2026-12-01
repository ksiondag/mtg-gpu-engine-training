// CR 118.12: optional costs are paid while the existing frame resolves.
// The request does not choose later targets or create a new priority window.
__device__ void request_optional_mana_payment(const ActionState &state, int amount) {
    int *header = state.header;
    if (amount < 0 || !header[H_STACK_COUNT]) {
        fail(header, ERR_PROGRAM);
        return;
    }
    const int *frame = state.stack + (header[H_STACK_COUNT] - 1) * FRAME_WORDS;
    if (begin_resolution_choice(state, CHOICE_KIND_OPTIONAL_MANA_PAYMENT, frame[FR_CONTROLLER],
            frame[FR_INSTANCE], frame[FR_SOURCE], frame[FR_INCARNATION])) {
        header[H_PAYMENT_AMOUNT] = amount;
        header[H_PAYMENT_PLAYER] = frame[FR_CONTROLLER];
    }
}

__device__ bool preflight_optional_mana_payment(const ActionState &state, const int *command,
    const int *requests, const int *payments, int payment_capacity, const int *&request,
    int &events) {
    int *header = state.header;
    if (header[H_STACK_COUNT] <= 0 || header[H_STACK_COUNT] > QUEUE ||
        header[H_MODE] != M_OBJECT_CHOICE ||
        header[H_CHOICE_KIND] != CHOICE_KIND_OPTIONAL_MANA_PAYMENT ||
        command[C_KIND] != CMD_CHOOSE_RESOLUTION ||
        !resolution_choice_identity(
            state, command[RESOLUTION_CHOICE_CMD_PLAYER], command[RESOLUTION_CHOICE_CMD_REQUEST])) {
        fail(header, ERR_COMMAND);
        return false;
    }
    const int *frame = state.stack + (header[H_STACK_COUNT] - 1) * FRAME_WORDS;
    int player = frame[FR_CONTROLLER], source = frame[FR_SOURCE],
        incarnation = frame[FR_INCARNATION];
    int selected = command[RESOLUTION_CHOICE_CMD_VALUE];
    events = 0;
    request = nullptr;
    if (selected != -1) {
        if (selected < 0 || selected >= header[H_ANNOUNCEMENT_COUNT]) {
            fail(header, ERR_COMMAND);
            return false;
        }
        request = requests + selected * ANNOUNCEMENT_WORDS;
        if (request[ANN_KIND] != ANN_KIND_PAY_COST || request[ANN_SLOT] != source ||
            request[ANN_INCARNATION] != incarnation) {
            fail(header, ERR_COMMAND);
            return false;
        }
        int colored[MANA_TYPE_COUNT] = {};
        ManaCostView cost = {header[H_PAYMENT_AMOUNT], colored, 0, 0};
        if (!validate_payment(state, request, player, payments, payment_capacity, cost, events)) {
            return false;
        }
    }
    if (events > EVENTS || header[H_BOUNDARY_GROUP] == 2147483647) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    return true;
}

__device__ void apply_optional_mana_payment(const ActionState &state, const int *command,
    const int *requests, const int *payments, int payment_capacity) {
    const int *request = nullptr;
    int events = 0;
    if (!preflight_optional_mana_payment(
            state, command, requests, payments, payment_capacity, request, events)) {
        return;
    }
    int *header = state.header;
    const int *frame = state.stack + (header[H_STACK_COUNT] - 1) * FRAME_WORDS;
    int player = frame[FR_CONTROLLER], source = frame[FR_SOURCE],
        incarnation = frame[FR_INCARNATION];
    // Payment preflight completed before taps, spending or continuation changes.
    ++header[H_BOUNDARY_GROUP];
    begin_turn_events(header, CONT_RESOLVE_EFFECT);
    trace(header, state.logs, T_PAYMENT_CHOICE, source, incarnation, frame[FR_INSTANCE],
        request ? header[H_PAYMENT_AMOUNT] : -1, player, header[H_BOUNDARY_GROUP], state.tracing);
    if (request) {
        commit_payment(state, request, player, payments, source, incarnation, frame[FR_INSTANCE]);
    }
    // Choosing to pay is the result, even when a zero cost spends no mana.
    header[H_VALUE] = request != nullptr;
    ++header[H_PC];
    ++header[H_COMMAND];
    finish_resolution_choice(header);
    if (header[H_MODE] != M_ERROR) {
        header[H_MODE] = header[H_EVENT_COUNT] ? M_MATCH : M_RESOLVE;
    }
}
