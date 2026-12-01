// CR608.2g/707.12: an actual pending resolution cast has no priority window.
// This guard is also consumed by resolution_cast_permitted in announcement.cuh.
__device__ bool pending_resolution_cast(const ActionState &state, int player) {
    const int *header = state.header;
    if (header[H_MODE] != M_OBJECT_CHOICE ||
        (header[H_CHOICE_KIND] != CHOICE_KIND_RESOLUTION_CAST &&
            header[H_CHOICE_KIND] != CHOICE_KIND_RESOLUTION_COPY_CAST) ||
        header[H_CHOICE_ANSWER] != -1 || player < 0 || player >= PLAYER_COUNT ||
        player != header[H_CHOICE_PLAYER] || header[H_STACK_COUNT] <= 0 ||
        header[H_STACK_COUNT] > QUEUE) {
        return false;
    }
    const int *parent = state.stack + (header[H_STACK_COUNT] - 1) * FRAME_WORDS;
    return parent[FR_VALID] == 1 && parent[FR_INSTANCE] == header[H_CHOICE_FRAME];
}

// Only the diagnostic header is writable. prepare_mana_source is the very same
// producer service consumed by validate_payment/commit_payment, at the actual
// pre-cost source lifetime. No standalone activation is attempted during M_OBJECT_CHOICE.
__device__ bool query_mana_plan_source(
    const ActionState &state, const int *route, int player, int &error, int &mode, int *facts) {
    facts[0] = -1;
    for (int word = 1; word < 5; ++word) {
        facts[word] = 0;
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
    bool accepted = false;
    if (player < 0 || player >= PLAYER_COUNT || route[ANN_KIND] != ANN_KIND_ACTIVATE) {
        fail(header, ERR_COMMAND);
    } else {
        bool clean = true;
        for (int word = ANN_PLAN_START; word < ANNOUNCEMENT_WORDS; ++word) {
            clean &= word == ANN_MANA_CHOICE || !route[word];
        }
        ManaSourceActivation production;
        if (!clean) {
            fail(header, ERR_COMMAND);
        } else if (prepare_mana_source(query, route[ANN_SLOT], route[ANN_INCARNATION],
                       route[ANN_ABILITY], player, route[ANN_MANA_CHOICE], production)) {
            facts[0] = production.color;
            facts[1] = production.amount;
            facts[2] = production.restriction;
            facts[3] = production.red_bonus;
            const int *ability =
                resolve_activated_ability(query, route[ANN_SLOT], route[ANN_ABILITY], player);
            if (ability) {
                facts[4] = ability[ACTIVATION_SACRIFICE];
                accepted = true;
            }
        }
    }
    error = header[H_ERROR];
    mode = header[H_MODE];
    if (!accepted) {
        facts[0] = -1;
        for (int word = 1; word < 5; ++word) {
            facts[word] = 0;
        }
    }
    return accepted;
}

// The caller supplies the actual typed resolution window before this pure producer query.
__device__ bool query_resolution_payment_source(
    const ActionState &state, const int *route, int player, int &error, int &mode, int *facts) {
    if (!pending_resolution_cast(state, player)) {
        facts[0] = -1;
        for (int word = 1; word < 5; ++word) {
            facts[word] = 0;
        }
        error = ERR_COMMAND;
        mode = M_ERROR;
        return false;
    }
    return query_mana_plan_source(state, route, player, error, mode, facts);
}

// Enumerate complete independent profile/color bundles, preserving the exact
// pending-resolution actor. Count includes rejected candidates, as on AQ10.
__device__ void query_resolution_resources_for_player(const ActionState &state, int *requests,
    int *players, int *outcomes, int *facts, int *summary, int capacity, int player) {
    int mode = state.header[H_MODE];
    summary[0] = summary[1] = 0;
    summary[2] = mode;
    for (int row = 0; row < capacity; ++row) {
        for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
            requests[row * ANNOUNCEMENT_WORDS + word] = 0;
        }
        players[row] = player;
        outcomes[row * 3] = outcomes[row * 3 + 1] = 0;
        outcomes[row * 3 + 2] = mode;
        facts[row * 5] = -1;
        for (int word = 1; word < 5; ++word) {
            facts[row * 5 + word] = 0;
        }
    }
    if (player < 0 || player >= PLAYER_COUNT ||
        state.header[H_COMMAND] != state.header[H_COMMAND_COUNT]) {
        summary[1] = ERR_COMMAND;
        return;
    }
    for (int slot = 1; slot < state.slots; ++slot) {
        const int *object = state.objects + slot * OBJECT_WORDS;
        if ((object[F_ZONE] >= 0 && object[F_ZONE] != Z_BATTLEFIELD) ||
            (object[F_CONTROLLER] >= 0 && object[F_CONTROLLER] != player)) {
            continue;
        }
        if (object[F_ZONE] < 0 || object[F_CONTROLLER] < 0 || object[F_DEFINITION] < 0 ||
            object[F_INCARNATION] <= 0) {
            summary[1] = ERR_UNKNOWN;
            continue;
        }
        for (int index = 0; index < state.activation_count; ++index) {
            const int *profile = state.activations + index * ACTIVATION_WORDS;
            if (!profile[ACTIVATION_MANA] ||
                (!profile[ACTIVATION_GRANTING_ABILITY] &&
                    profile[ACTIVATION_DEFINITION] != object[F_DEFINITION])) {
                continue;
            }
            int error = 0;
            const int *actual =
                lookup_activated_ability(state, slot, profile[ACTIVATION_ABILITY], player, error);
            if (error) {
                summary[1] = error;
            }
            if (actual != profile) {
                continue;
            }
            int colors = profile[ACTIVATION_COLOR_CHOICES];
            if (colors & ~31) {
                summary[1] = ERR_PROGRAM;
                continue;
            }
            for (int variant = 0; variant < MANA_TYPE_COUNT; ++variant) {
                if (colors ? !(colors & (1 << variant)) : variant != 0) {
                    continue;
                }
                int row = summary[0];
                if (row == capacity) {
                    summary[1] = ERR_CAPACITY;
                    return;
                }
                ++summary[0];
                int *request = requests + row * ANNOUNCEMENT_WORDS;
                request[ANN_KIND] = ANN_KIND_ACTIVATE;
                request[ANN_SLOT] = slot;
                request[ANN_INCARNATION] = object[F_INCARNATION];
                request[ANN_ABILITY] = profile[ACTIVATION_ABILITY];
                request[ANN_MANA_CHOICE] = colors ? variant : -1;
                int result_mode = mode;
                bool accepted = query_mana_plan_source(
                    state, request, player, error, result_mode, facts + row * 5);
                outcomes[row * 3] = accepted;
                outcomes[row * 3 + 1] = error;
                outcomes[row * 3 + 2] = result_mode;
            }
        }
    }
}

__device__ void query_resolution_resources(const ActionState &state, int *requests, int *players,
    int *outcomes, int *facts, int *summary, int capacity) {
    int player = state.header[H_CHOICE_PLAYER];
    query_resolution_resources_for_player(state, requests, players, outcomes, facts, summary,
        capacity, pending_resolution_cast(state, player) ? player : -1);
}

// Selected cost/route compatibility, independent of target legality and total
// affordability. All additional-cost laws remain in their native consumer guards.
__device__ bool query_resolution_cost_route(const ActionState &state, const int *proposal,
    const int *route, int player, int &error, int &mode) {
    int header[HEADER_WORDS];
    for (int word = 0; word < HEADER_WORDS; ++word) {
        header[word] = state.header[word];
    }
    SourceInfoState information = *state.source_info;
    information.header = header;
    ActionState query = state;
    query.header = header;
    query.source_info = &information;
    mode = header[H_MODE];
    if (header[H_COMMAND] != header[H_COMMAND_COUNT] ||
        !resolution_cast_permitted(query, proposal, player)) {
        error = ERR_COMMAND;
        mode = M_ERROR;
        return false;
    }
    const int *card =
        card_definition(query, query.objects[proposal[ANN_SLOT] * OBJECT_WORDS + F_DEFINITION]);
    if (!card) {
        error = ERR_UNKNOWN;
        mode = M_ERROR;
        return false;
    }
    int production[5];
    if (!query_resolution_payment_source(query, route, player, error, mode, production)) {
        return false;
    }
    int request[ANNOUNCEMENT_WORDS];
    for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
        request[word] = proposal[word];
    }
    request[ANN_PLAN_START] = 0;
    request[ANN_PLAN_COUNT] = 1;
    int payment[PAYMENT_SOURCE_WORDS] = {
        route[ANN_SLOT], route[ANN_INCARNATION], route[ANN_ABILITY], route[ANN_MANA_CHOICE]};
    int events = 0, departures = 0;
    ManaCostView unused_cost = {};
    bool accepted = select_additional_spell_cost(query, card, request, unused_cost) &&
                    preflight_behold(query, card, request, player, unused_cost, events) &&
                    behold_survives_mana_plan(query, request, payment) &&
                    preflight_spell_sacrifice(query, card, request, player, payment, departures);
    error = header[H_ERROR];
    mode = header[H_MODE];
    return accepted;
}
