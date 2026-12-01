// Known other zones/controllers are outside this native option domain. Unknown
// potentially owned battlefield facts remain explicit rather than false negatives.
__device__ bool query_unless_sacrifice_member(
    const ActionState &state, const int *row, int player) {
    int slot = row[PAY_SLOT];
    if (slot <= 0 || slot >= state.slots) {
        fail(state.header, ERR_STALE);
        return false;
    }
    const int *object = state.objects + slot * OBJECT_WORDS;
    if ((object[F_ZONE] >= 0 && object[F_ZONE] != Z_BATTLEFIELD) ||
        (object[F_CONTROLLER] >= 0 && object[F_CONTROLLER] != player)) {
        fail(state.header, ERR_COMMAND);
        return false;
    }
    if (object[F_ZONE] < 0 || object[F_CONTROLLER] < 0) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    return preflight_unless_sacrifice_member(state, row, player) &&
           validate_zone_movement(state.header, object, Z_GRAVEYARD, state.source_info);
}

// Exact selected-card prefix; this query produces only derived caller-owned
// requests/plans. It does not move a participant or advance the resolving frame.
__device__ void query_resolution_nonmana_option(const ActionState &state, const int *prefix,
    int candidate, int *request, int *command, int *payments, int &player, int *outcome) {
    for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
        request[word] = 0;
    }
    for (int word = 0; word < COMMAND_WORDS; ++word) {
        command[word] = 0;
    }
    outcome[0] = outcome[1] = 0;
    outcome[2] = state.header[H_MODE];
    int source = 0, incarnation = 0, instance = 0;
    player = -1;
    if (state.header[H_MODE] != M_UNLESS_PAYMENT || state.header[H_PAYMENT_AMOUNT] >= 0 ||
        !pending_resolution_mana_payment(state, player, source, incarnation, instance)) {
        outcome[1] = ERR_COMMAND;
        return;
    }
    int amount = state.header[H_PAYMENT_AMOUNT];
    if (amount == (-2147483647 - 1)) {
        outcome[1] = ERR_PROGRAM;
        return;
    }
    bool discard = amount == -1;
    int required = discard ? 1 : -amount - UNLESS_COST_SACRIFICE_OFFSET;
    int selected = prefix[0];
    if (required < 1 || required > 3 || selected < 0 || selected > required ||
        (discard && selected)) {
        outcome[1] = ERR_UNSUPPORTED;
        return;
    }
    int header[HEADER_WORDS];
    for (int word = 0; word < HEADER_WORDS; ++word) {
        header[word] = state.header[word];
    }
    SourceInfoState information = *state.source_info;
    information.header = header;
    ActionState query = state;
    query.header = header;
    query.source_info = &information;
    // Prefix members retain exact lifetimes and the actual native member guard,
    // even when the next model decision is to decline rather than complete.
    int chosen[3] = {};
    for (int index = 0; index < selected; ++index) {
        int slot = prefix[1 + index * 2], life = prefix[2 + index * 2];
        int row[PAYMENT_SOURCE_WORDS] = {slot, life, 0, 0};
        if (!query_unless_sacrifice_member(query, row, player)) {
            outcome[1] = header[H_ERROR] ? header[H_ERROR] : ERR_STALE;
            return;
        }
        for (int prior = 0; prior < index; ++prior) {
            if (chosen[prior] == slot) {
                outcome[1] = ERR_STALE;
                return;
            }
        }
        chosen[index] = slot;
        for (int word = 0; word < PAYMENT_SOURCE_WORDS; ++word) {
            payments[index * PAYMENT_SOURCE_WORDS + word] = row[word];
        }
    }
    bool decline = candidate == 0, confirm = candidate == 1;
    int actual = candidate - 1;
    if (candidate < 0 || (!decline && !confirm && (actual <= 0 || actual >= state.slots)) ||
        (confirm && (discard || selected != required)) ||
        (!decline && !confirm && !discard && selected == required)) {
        return;
    }
    request[ANN_KIND] = ANN_KIND_PAY_COST;
    request[ANN_SLOT] = source;
    request[ANN_INCARNATION] = incarnation;
    command[0] = CMD_PAY_UNLESS;
    command[1] = decline ? -1 : 0;
    command[2] = player;
    if (!decline) {
        if (discard) {
            // The actual selected-discard preflight owns cardness, visibility,
            // public-disclosure waits, replacement and discard history.
            if (!hand_card(query, actual, player)) {
                const int *object = query.objects + actual * OBJECT_WORDS;
                outcome[1] = ((object[F_ZONE] >= 0 && object[F_ZONE] != Z_HAND) ||
                                 (object[F_OWNER] >= 0 && object[F_OWNER] != player))
                                 ? ERR_COMMAND
                                 : ERR_UNKNOWN;
                request[ANN_KIND] = 0;
                return;
            }
            request[ANN_DISCARD_SLOT] = actual;
            request[ANN_DISCARD_INCARNATION] = query.objects[actual * OBJECT_WORDS + F_INCARNATION];
        } else {
            if (!confirm) {
                for (int prior = 0; prior < selected; ++prior) {
                    if (chosen[prior] == actual) {
                        request[ANN_KIND] = 0;
                        return;
                    }
                }
                int life = query.objects[actual * OBJECT_WORDS + F_INCARNATION];
                int row[PAYMENT_SOURCE_WORDS] = {actual, life, 0, 0};
                if (!query_unless_sacrifice_member(query, row, player)) {
                    outcome[1] = header[H_ERROR];
                    request[ANN_KIND] = 0;
                    return;
                }
                chosen[selected] = actual;
                for (int word = 0; word < PAYMENT_SOURCE_WORDS; ++word) {
                    payments[selected * PAYMENT_SOURCE_WORDS + word] = row[word];
                }
                ++selected;
            }
            // Membership/movement guards are shared with the consumer. The
            // remaining members have only additive native departure-fact cost;
            // smallest required facts give an exact completion-capacity witness.
            while (selected < required) {
                int best = 0, needed = 2147483647, uncertain = 0;
                for (int slot = 1; slot < state.slots; ++slot) {
                    bool used = false;
                    for (int prior = 0; prior < selected; ++prior) {
                        used |= chosen[prior] == slot;
                    }
                    if (used) {
                        continue;
                    }
                    header[H_ERROR] = 0;
                    header[H_MODE] = state.header[H_MODE];
                    int row[PAYMENT_SOURCE_WORDS] = {
                        slot, query.objects[slot * OBJECT_WORDS + F_INCARNATION], 0, 0};
                    bool eligible = query_unless_sacrifice_member(query, row, player);
                    if (!eligible) {
                        int error = header[H_ERROR];
                        if (error != ERR_COMMAND && error != ERR_STALE) {
                            uncertain = error ? error : ERR_UNKNOWN;
                        }
                        continue;
                    }
                    int facts = required_departure_facts(information, slot);
                    if (facts < needed) {
                        best = slot;
                        needed = facts;
                    }
                }
                if (!best) {
                    outcome[1] = uncertain ? uncertain : ERR_COMMAND;
                    request[ANN_KIND] = 0;
                    return;
                }
                chosen[selected] = best;
                int *row = payments + selected * PAYMENT_SOURCE_WORDS;
                row[PAY_SLOT] = best;
                row[PAY_INCARNATION] = query.objects[best * OBJECT_WORDS + F_INCARNATION];
                row[PAY_ABILITY] = row[PAY_MANA_CHOICE] = 0;
                ++selected;
            }
            request[ANN_SACRIFICE_START] = 0;
            request[ANN_SACRIFICE_COUNT] = required;
        }
    }
    int error = 0, mode = state.header[H_MODE];
    outcome[0] = query_resolution_payment(state, request, command, payments, 31, error, mode);
    outcome[1] = error;
    outcome[2] = mode;
    if (!outcome[0]) {
        // A public-disclosure wait is incomplete, never a missing legal offer.
        if (!error && mode != state.header[H_MODE]) {
            outcome[1] = ERR_UNKNOWN;
        }
        request[ANN_KIND] = 0;
    }
}
