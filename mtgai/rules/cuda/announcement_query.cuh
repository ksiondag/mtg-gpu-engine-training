// Read-only native preflight over independent per-game request batches.
// Same borrowed ActionState layout as rules_advance; no query writes to gameplay.
enum AnnouncementTargetQuery {
    AQ_TARGETS_NONE = 0,
    AQ_TARGETS_ADMISSION = 1,
    AQ_TARGETS_CHOICE = 2,
    AQ_SELECTED_MOVEMENT_CHOICE = 3,
    AQ_PARTICIPANT_ADMISSION = 4,
    AQ_SELECTED_DISCARD_CHOICE = 5,
    AQ_LIVE_GRANTED_ACTIVATIONS = 6,
    AQ_SELECTED_TAP_FIRST_CHOICE = 7,
    AQ_SELECTED_TAP_SECOND_CHOICE = 8,
    AQ_ACTIVATION_COMPONENT = 9,
    AQ_MANA_RESOURCES = 10,
    AQ_LOCKED_MANA_CONSUMPTION = 11,
    AQ_CAST_TARGET_COMPONENT = 12,
    AQ_SPELL_COST_COMPONENT = 13,
    AQ_SPELL_COST_ROUTE = 14,
    AQ_LOCKED_COMPLETE = 15,
    AQ_SPELL_COST_EMISSION = 16,
    AQ_LOCKED_ROUTE = 17,
    AQ_RESOLUTION_RESOURCES = 18,
    AQ_RESOLUTION_COST_ROUTE = 19,
    AQ_FUNDING_COST_MASK = 20,
    AQ_RESOLUTION_FUNDING_COST_MASK = 21,
    AQ_CONVOKE = 22,
    AQ_FUNDING_DEMAND_MASK = 25,
    AQ_RESOLUTION_FUNDING_DEMAND_MASK = 26,
    AQ_RESOLUTION_PAYMENT_RESOURCES = 23,
    AQ_RESOLUTION_PAYMENT_PREFLIGHT = 24,
    AQ_RESOLUTION_NONMANA_OPTION = 27
};
// Compact transport uses exactly the same native compatibility consumer as
// routes14/19. A byte owns one independent proposal/resource pair; inactive
// rows retain the old outcome0/error0 -> unknown(-1) mask sentinel.
__device__ signed char funding_route_mask(bool accepted, int error) {
    return accepted && !error ? 1 : error == ERR_COMMAND || error == ERR_STALE ? 0 : -1;
}

__device__ bool funding_route_row(int *requests, const int *routes, int games, int count,
    int resources, int row, bool asked, int &request_row, int *&proposal, const int *&route,
    signed char *masks) {
    long long total = (long long)games * count * resources;
    if (games <= 0 || count <= 0 || resources <= 0 || row < 0 || row >= total) {
        return false;
    }
    int game = row / (count * resources);
    request_row = game * count + (row % (count * resources)) / resources;
    proposal = requests + (long long)request_row * ANNOUNCEMENT_WORDS;
    route = routes + ((long long)game * resources + row % resources) * ANNOUNCEMENT_WORDS;
    if (!asked ||
        !(proposal[ANN_KIND] == ANN_KIND_ACTIVATE ||
            (proposal[ANN_KIND] == ANN_KIND_CAST &&
                (proposal[ANN_BEHOLD_SLOT] || proposal[ANN_SACRIFICE_SLOT] ||
                    proposal[ANN_DISCARD_SLOT]))) ||
        !route[ANN_KIND]) {
        masks[row] = -1;
        return false;
    }
    return true;
}

// Sole consumer of the optional consumption capture; keep its declaration out
// of unrelated rule/shared headers and its maintained body in announcement.cuh.
__device__ bool query_announcement_consumption(const ActionState &state, const int *request,
    int player, const int *payments, int payment_capacity, const int *observations, bool staged,
    int &error, int &mode, int *facts);

// Only this query consumer imports the maintained locked completion context.
__device__ bool query_locked_mana_consumption(const ActionState &state, const int *request,
    int player, int transaction, int &error, int &mode, int *facts);

__device__ bool query_locked_completion(const ActionState &state, const int *request, int player,
    int transaction, const int *payments, int capacity, int &error, int &mode);

__device__ bool query_locked_route(const ActionState &state, const int *route, int player,
    int transaction, const int *payments, int capacity, const int *observations, int &error,
    int &mode);

// Sole query consumer imports existing payment/envelope guards unchanged.
__device__ bool preflight_convoke(const ActionState &state, const int *card, const int *request,
    int player, const int *payments, int capacity, const ManaCostView &locked,
    ManaCostView &payable, int *colored, int &events);
__device__ int *locked_announcement_frame(
    const ActionState &state, const int *request, int player, int transaction);
__device__ bool locked_spell_envelope(const ActionState &state, const int *request);
__device__ bool query_announcement_locked_invoice(const ActionState &state, const int *request,
    int player, const int *payments, int payment_capacity, const int *observations, int &error,
    int &mode, int *invoice);
__device__ int linked_exile_cast_permitted(
    const ActionState &state, int slot, int incarnation, int player);
__device__ bool payable_any_type(
    const ActionState &state, bool enabled, ManaCostView &cost, int *colored);

// Residual demand and each possible next contribution are certified by the
// actual native convoke preflight. Masks are costs, never mana activations.
// bit6 is generic substitution; bits0..4 are actual current creature colors.
__device__ bool query_convoke(const ActionState &state, const int *request, int player,
    int transaction, const int *payments, int capacity, const int *observations, int &error,
    int &mode, int *invoice, int *masks) {
    for (int slot = 0; slot < state.slots; ++slot) {
        masks[slot] = -1;
    }
    for (int word = 0; word < 9; ++word) {
        invoice[word] = word ? 0 : -1;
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
    if (request[ANN_KIND] == ANN_KIND_CAST && !transaction) {
        accepted = query_announcement_locked_invoice(
            state, request, player, payments, capacity, observations, error, mode, invoice);
    } else if (request[ANN_KIND] == ANN_KIND_PAY_COST) {
        int *frame = locked_announcement_frame(query, request, player, transaction);
        if (frame && !header[H_ANNOUNCEMENT_ACTIVATION_PROFILE] &&
            locked_spell_envelope(query, request)) {
            invoice[0] = header[H_ANNOUNCEMENT_GENERIC];
            for (int color = 0; color < 6; ++color) {
                invoice[1 + color] = header[H_ANNOUNCEMENT_WHITE + color];
            }
            invoice[7] = header[H_ANNOUNCEMENT_HYBRID_MASK];
            invoice[8] = header[H_ANNOUNCEMENT_HYBRID_COUNT];
            accepted = true;
        }
    }
    if (!accepted) {
        error = error ? error : header[H_ERROR];
        mode = header[H_MODE];
        return false;
    }
    const int *card =
        card_definition(query, query.objects[request[ANN_SLOT] * OBJECT_WORDS + F_DEFINITION]);
    int colored[6], original[6], events = 0;
    for (int color = 0; color < 6; ++color) {
        original[color] = invoice[1 + color];
    }
    ManaCostView locked = {invoice[0], original, invoice[7], invoice[8]}, payable;
    if (!card || !preflight_convoke(query, card, request, player, payments, capacity, locked,
                     payable, colored, events)) {
        error = card ? header[H_ERROR] : ERR_UNKNOWN;
        mode = header[H_MODE];
        return false;
    }
    bool any_type = transaction
                        ? header[H_ANNOUNCEMENT_ANY_TYPE]
                        : query.objects[request[ANN_SLOT] * OBJECT_WORDS + F_ZONE] == Z_EXILE &&
                              linked_exile_cast_permitted(
                                  query, request[ANN_SLOT], request[ANN_INCARNATION], player) == 1;
    if (!payable_any_type(query, any_type, payable, colored)) {
        error = header[H_ERROR];
        mode = header[H_MODE];
        return false;
    }
    invoice[0] = payable.generic;
    for (int color = 0; color < 6; ++color) {
        invoice[1 + color] = payable.colored[color];
    }
    invoice[7] = payable.hybrid_mask;
    invoice[8] = payable.hybrid_count;
    for (int slot = 0; slot < state.slots; ++slot) {
        masks[slot] = 0;
    }
    bool remaining = payable.generic || payable.hybrid_count;
    for (int color = 0; color < 6; ++color) {
        remaining |= colored[color] != 0;
    }
    if (!(card[CARD_KEYWORDS] & KW_CONVOKE) || !remaining) {
        error = 0;
        mode = state.header[H_MODE];
        return true;
    }
    // The proposal contains actual selected cost participants. Their native
    // validation above precedes all prospective substitution certificates.
    int chosen[ANNOUNCEMENT_WORDS];
    for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
        chosen[word] = request[word];
    }
    int rows[32 * PAYMENT_SOURCE_WORDS];
    int count = request[ANN_CONVOKE_COUNT];
    if (count >= 31) {
        error = 0;
        mode = state.header[H_MODE];
        return true;
    }
    for (int index = 0; index < count; ++index) {
        for (int word = 0; word < PAYMENT_SOURCE_WORDS; ++word) {
            rows[index * PAYMENT_SOURCE_WORDS + word] =
                payments[(request[ANN_CONVOKE_START] + index) * PAYMENT_SOURCE_WORDS + word];
        }
    }
    chosen[ANN_CONVOKE_START] = 0;
    chosen[ANN_CONVOKE_COUNT] = count + 1;
    // A source plan is never supplied by these constructor queries. Refuse
    // rather than silently dropping native source-plan overlap validation.
    if (request[ANN_PLAN_COUNT]) {
        error = ERR_COMMAND;
        mode = M_ERROR;
        return false;
    }
    for (int slot = 1; slot < state.slots; ++slot) {
        for (int choice = -1; choice < 5; ++choice) {
            header[H_ERROR] = state.header[H_ERROR];
            header[H_MODE] = state.header[H_MODE];
            int *row = rows + count * PAYMENT_SOURCE_WORDS;
            row[PAY_SLOT] = slot;
            row[PAY_INCARNATION] = state.objects[slot * OBJECT_WORDS + F_INCARNATION];
            row[PAY_ABILITY] = 0;
            row[PAY_MANA_CHOICE] = choice;
            int next_colored[6], next_events = 0;
            ManaCostView next;
            if (preflight_convoke(query, card, chosen, player, rows, 32, locked, next, next_colored,
                    next_events)) {
                if (masks[slot] >= 0) {
                    masks[slot] |= 1 << (choice < 0 ? 6 : choice);
                }
            } else if (header[H_ERROR] != ERR_COMMAND && header[H_ERROR] != ERR_STALE) {
                masks[slot] = -1;
            }
        }
    }
    error = 0;
    mode = state.header[H_MODE];
    return true;
}

// Serial per-game enumeration keeps every physical source/profile/color route
// bundled. Ordinary native preflight owns costs and production; this service
// never turns a multi-unit activation into independent tap/sacrifice resources.
__device__ void query_mana_resources(const ActionState &state, const int *payments,
    int payment_capacity, const int *observations, int *requests, int *players, int *outcomes,
    int *facts, int *summary, int capacity) {
    int player = state.header[H_PRIORITY];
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
    if ((mode != M_PRIORITY && mode != M_ANNOUNCEMENT) || player < 0 || player >= PLAYER_COUNT ||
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
            int choices = profile[ACTIVATION_COLOR_CHOICES];
            if (choices & ~31) {
                summary[1] = ERR_PROGRAM;
                continue;
            }
            for (int variant = 0; variant < MANA_TYPE_COUNT; ++variant) {
                if (choices ? !(choices & (1 << variant)) : variant != 0) {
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
                request[ANN_MANA_CHOICE] = choices ? variant : -1;
                int result_mode = mode;
                error = 0;
                bool accepted = query_mana_activation(state, request, player, payments,
                    payment_capacity, observations, error, result_mode, facts + row * 5);
                outcomes[row * 3] = accepted;
                outcomes[row * 3 + 1] = error;
                outcomes[row * 3 + 2] = result_mode;
            }
        }
    }
}

extern "C" __global__ void rules_query_announcements(int *all_headers, int *all_objects,
    int *all_subscriptions, int *all_events, int *all_pending, int *all_stack, int *all_mana,
    int *all_stats, int *all_effects, int *all_look_history, int *all_look_known,
    int *all_look_state, const int *all_look_observations, int *all_target_options, int *all_combat,
    const int *all_declarations, int *all_permissions, int *all_turn_objects,
    const int *all_draw_observations, const int *all_public_move_observations,
    int public_move_observation_capacity, const int *all_selections, int selection_capacity,
    const int *all_announcements, int announcement_capacity, const int *all_payments,
    int payment_capacity, const int *all_action_observations, int *all_resolution_snapshot,
    const int *definitions, int definition_count, const int *activations, int activation_count,
    const int *spell_modes, int spell_mode_count, const int *templates, int template_count,
    const int *all_commands, const int *all_moves, const int *programs,
    const int *source_requirements, int *all_source_lki, int *all_trace, int games, int slots,
    int move_capacity, int program_count, int budget, int tracing, const int *public_colors,
    int public_color_count, int *all_restricted_mana, const int *all_restricted_spends,
    int restricted_spend_capacity, const int *all_search_observations,
    const int *search_definitions, int search_definition_count, int search_observation_capacity,
    int *all_spell_copy_snapshots, int *all_library_positions, int library_position_banks,
    const int *work_budgets, int *query_requests, int *query_players, const bool *query_staged,
    int *query_outcomes, int *query_invoices, int capture_invoices, int *query_mana_facts,
    int capture_mana, const int *requested_sources, int requested_stride, int requested_offset,
    int target_query, const int *selected_sources, int source_stride, int source_offset,
    int request_count, int query_count) {
    int row = blockIdx.x * blockDim.x + threadIdx.x;
    if (row >= games * query_count) {
        return;
    }
    bool live_grants = target_query == AQ_LIVE_GRANTED_ACTIVATIONS;
    bool mana_resources = target_query == AQ_MANA_RESOURCES ||
                          target_query == AQ_RESOLUTION_RESOURCES ||
                          target_query == AQ_RESOLUTION_PAYMENT_RESOURCES;
    bool spell_cost_emission = target_query == AQ_SPELL_COST_EMISSION;
    if ((live_grants || mana_resources || spell_cost_emission) && row % query_count) {
        return;
    }
    int game = row / query_count;
    int *header = all_headers + game * HEADER_WORDS;
    bool compact_funding =
        target_query == AQ_FUNDING_COST_MASK || target_query == AQ_RESOLUTION_FUNDING_COST_MASK;
    bool sparse_funding =
        target_query == AQ_FUNDING_DEMAND_MASK || target_query == AQ_RESOLUTION_FUNDING_DEMAND_MASK;
    const int *funding_demand = nullptr;
    int demanded_pairs = 0;
    if (sparse_funding) {
        funding_demand = requested_sources + game * requested_stride;
        demanded_pairs =
            funding_demand_pairs(funding_demand, request_count, source_stride / ANNOUNCEMENT_WORDS);
        if (demanded_pairs < 0) {
            // A malformed private schedule cannot authorize stale mask bytes.
            // Unknown-fill the full valid allocation, never manufacture NO_MATCH.
            int capacity = source_stride / ANNOUNCEMENT_WORDS;
            signed char *masks = reinterpret_cast<signed char *>(query_mana_facts) +
                                 (long long)game * request_count * capacity;
            for (int item = row % query_count; item < request_count * capacity;
                item += query_count) {
                masks[item] = -1;
            }
            return;
        }
        if (!demanded_pairs) {
            return;
        }
    }
    bool selected_query =
        target_query == AQ_CAST_TARGET_COMPONENT || target_query == AQ_TARGETS_CHOICE ||
        target_query == AQ_SELECTED_MOVEMENT_CHOICE || target_query == AQ_SELECTED_DISCARD_CHOICE ||
        target_query == AQ_SELECTED_TAP_FIRST_CHOICE ||
        target_query == AQ_SELECTED_TAP_SECOND_CHOICE || target_query == AQ_ACTIVATION_COMPONENT ||
        target_query == AQ_SPELL_COST_COMPONENT;
    // Optional caller-owned query scheduling, never a legality predicate. A
    // skipped game returns the existing unused-row sentinel before borrowing any
    // native rule state, and cannot suppress another game's requested error/wait.
    bool asked = !requested_stride || requested_sources[game * requested_stride + requested_offset];
    if (target_query == AQ_RESOLUTION_NONMANA_OPTION && !asked) {
        return;
    }
    int input = sparse_funding ? funding_demand[PMFD_FIRST]
                : (target_query == AQ_SPELL_COST_ROUTE ||
                      target_query == AQ_RESOLUTION_COST_ROUTE || compact_funding)
                    ? (row % query_count) / (source_stride / ANNOUNCEMENT_WORDS)
                : asked && selected_query ? selected_sources[game * source_stride + source_offset]
                                          : row % query_count;
    int component = target_query == AQ_ACTIVATION_COMPONENT
                        ? selected_sources[game * source_stride + source_offset + 1]
                        : -1;
    bool valid_component = target_query != AQ_ACTIVATION_COMPONENT ||
                           (component >= 0 && component <= 2 &&
                               row % query_count < (component == 2 ? 256 : slots + PLAYER_COUNT));
    bool valid_input = asked && input >= 0 && input < request_count && valid_component;
    int request_row = game * request_count + (valid_input ? input : 0);
    int *proposal = query_requests + (long long)request_row * ANNOUNCEMENT_WORDS;
    const int *compact_route = nullptr;
    if (compact_funding &&
        !funding_route_row(query_requests, selected_sources, games, request_count,
            source_stride / ANNOUNCEMENT_WORDS, row, asked, request_row, proposal, compact_route,
            reinterpret_cast<signed char *>(query_mana_facts))) {
        return;
    }
    if (target_query == AQ_CAST_TARGET_COMPONENT && valid_input) {
        int stack_count = header[H_STACK_COUNT];
        int domain =
            slots + PLAYER_COUNT +
            (proposal[ANN_KIND] == ANN_KIND_CAST && stack_count >= 0 && stack_count <= QUEUE
                    ? stack_count
                    : 0);
        valid_input = row % query_count < domain;
    }
    int *query_choices = query_mana_facts;
    if (target_query == AQ_SPELL_COST_COMPONENT) {
        for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
            query_choices[row * ANNOUNCEMENT_WORDS + word] = 0;
        }
    }
    // Zero-kind rows are unused proposal slots, not native ANNOUNCE commands.
    if (!live_grants && !mana_resources && !spell_cost_emission &&
        target_query != AQ_RESOLUTION_NONMANA_OPTION && (!valid_input || !proposal[ANN_KIND])) {
        if (capture_mana) {
            int words = target_query == AQ_CONVOKE ? slots
                        : capture_mana == 2 ? 7 + MANA_TYPE_COUNT +
                                                  RESTRICTED_MANA_LOTS * (RESTRICTED_LOT_WORDS + 1)
                                            : 5;
            int *facts = query_mana_facts + row * words;
            facts[0] = -1;
            for (int word = 1; word < words; ++word) {
                facts[word] = capture_mana == 2 || target_query == AQ_CONVOKE ? -1 : 0;
            }
        }
        if (capture_invoices) {
            int *invoice = query_invoices + row * (MANA_TYPE_COUNT + 3);
            for (int word = 0; word < MANA_TYPE_COUNT + 3; ++word) {
                invoice[word] = 0;
            }
            invoice[0] = -1;
        }
        int *outcome = query_outcomes + row * 3;
        outcome[0] = 0;
        outcome[1] = 0;
        outcome[2] = header[H_MODE];
        return;
    }
    int *objects = all_objects + (long long)game * slots * OBJECT_WORDS;
    int *subscriptions = all_subscriptions + game * SUBSCRIPTIONS * SUB_WORDS;
    int *events = all_events + game * EVENTS * EVENT_WORDS;
    int *pending = all_pending + game * QUEUE * FRAME_WORDS;
    int *stack = all_stack + game * QUEUE * FRAME_WORDS;
    int *mana = all_mana + game * MANA_WORDS;
    int *stats = all_stats + (long long)game * slots * STAT_WORDS;
    int *effects = all_effects + game * EFFECTS * EFFECT_WORDS;
    int *look_history = all_look_history + game * PLAYER_COUNT;
    int *target_options = all_target_options + (long long)game * slots;
    int *combat = all_combat + (long long)game * slots * COMBAT_WORDS;
    int *turn_objects = all_turn_objects + (long long)game * slots * TURN_OBJECT_WORDS;
    const int *observations =
        all_draw_observations + game * DRAW_OBSERVATIONS * DRAW_OBSERVATION_WORDS;
    const int *payments = all_payments + game * payment_capacity * PAYMENT_SOURCE_WORDS;
    const int *action_observations =
        all_action_observations + game * ACTION_OBSERVATIONS * ACTION_OBSERVATION_WORDS;
    int *logs = all_trace;
    const SourceInfoState source_info = {header, objects, stats, subscriptions, pending, stack,
        source_requirements, program_count,
        all_source_lki + game * SOURCE_FACTS * SOURCE_FACT_WORDS, effects, slots, definitions,
        definition_count, 0, 0, -1, turn_objects, {public_colors, public_color_count},
        search_definitions, search_definition_count};
    const ActionState actions = {header, objects, subscriptions, events, stack, mana, stats, combat,
        turn_objects, definitions, definition_count, activations, activation_count, spell_modes,
        spell_mode_count, templates, template_count, slots, logs, false, observations,
        all_resolution_snapshot + game * SNAPSHOT_WORDS, &source_info,
        all_look_known + game * PLAYER_COUNT, look_history,
        all_look_state + game * LOOK_STATE_WORDS,
        all_look_observations + game * LOOK_OBSERVATIONS * LOOK_OBSERVATION_WORDS, target_options,
        all_public_move_observations +
            (long long)game * public_move_observation_capacity * PUBLIC_MOVE_WORDS,
        {public_colors, public_color_count}, all_restricted_mana + game * RESTRICTED_MANA_WORDS,
        all_restricted_spends + game * restricted_spend_capacity * RESTRICTED_SPEND_WORDS,
        restricted_spend_capacity,
        all_search_observations +
            (long long)game * search_observation_capacity * SEARCH_OBSERVATION_WORDS,
        search_definitions, search_definition_count, search_observation_capacity,
        all_spell_copy_snapshots +
            (long long)game * SPELL_COPY_SNAPSHOTS * SPELL_COPY_SNAPSHOT_WORDS,
        effects, all_library_positions + (long long)game * library_position_banks * slots * 2,
        library_position_banks, programs};
    if (sparse_funding) {
        int resources = funding_demand[PMFD_RESOURCES];
        int capacity = source_stride / ANNOUNCEMENT_WORDS;
        signed char *masks = reinterpret_cast<signed char *>(query_mana_facts);
        for (int pair = row % query_count; pair < demanded_pairs; pair += query_count) {
            int item = funding_demand[PMFD_FIRST + pair / resources];
            int resource = pair % resources;
            const int *request =
                query_requests + ((long long)game * request_count + item) * ANNOUNCEMENT_WORDS;
            const int *route =
                selected_sources + ((long long)game * capacity + resource) * ANNOUNCEMENT_WORDS;
            int error = 0, mode = header[H_MODE];
            bool accepted = false;
            if (route[ANN_KIND]) {
                accepted = target_query == AQ_RESOLUTION_FUNDING_DEMAND_MASK
                               ? query_resolution_cost_route(actions, request, route,
                                     query_players[game * request_count + item], error, mode)
                               : query_spell_cost_route(actions, request, route,
                                     query_players[game * request_count + item], payments,
                                     payment_capacity, action_observations, error, mode);
            }
            masks[((long long)game * request_count + item) * capacity + resource] =
                funding_route_mask(accepted, error);
        }
        return;
    }
    // Compact routes return before any generic int32 outcome addressing or
    // writes. query_mana_facts is an explicitly validated int8 mask buffer here.
    if (compact_funding) {
        int error = 0, mode = header[H_MODE];
        bool accepted = target_query == AQ_RESOLUTION_FUNDING_COST_MASK
                            ? query_resolution_cost_route(actions, proposal, compact_route,
                                  query_players[request_row], error, mode)
                            : query_spell_cost_route(actions, proposal, compact_route,
                                  query_players[request_row], payments, payment_capacity,
                                  action_observations, error, mode);
        reinterpret_cast<signed char *>(query_mana_facts)[row] =
            funding_route_mask(accepted, error);
        return;
    }
    int *outcome = query_outcomes + row * 3;
    if (target_query == AQ_CONVOKE) {
        int error = 0, mode = header[H_MODE];
        outcome[0] = query_convoke(actions, proposal, query_players[request_row],
            selected_sources[request_row], payments, payment_capacity, action_observations, error,
            mode, query_invoices + row * 9, query_mana_facts + row * slots);
        outcome[1] = error;
        outcome[2] = mode;
        return;
    }
    if (target_query == AQ_RESOLUTION_NONMANA_OPTION) {
        int option = row % query_count;
        int *plan = query_mana_facts +
                    ((long long)game * request_count + option) * 31 * PAYMENT_SOURCE_WORDS;
        int *command = query_invoices + ((long long)game * request_count + option) * COMMAND_WORDS;
        ActionState payment_actions = actions;
        payment_actions.tracing = bool(tracing);
        query_resolution_nonmana_option(payment_actions, selected_sources + game * source_stride,
            option, proposal, command, plan, query_players[request_row], outcome);
        if (outcome[0] && proposal[ANN_SACRIFICE_COUNT]) {
            proposal[ANN_SACRIFICE_START] += option * 31;
        }
        return;
    }
    if (target_query == AQ_RESOLUTION_PAYMENT_PREFLIGHT) {
        int error = 0, mode = header[H_MODE];
        ActionState payment_actions = actions;
        payment_actions.tracing = bool(tracing);
        outcome[0] = query_resolution_payment(payment_actions, proposal,
            selected_sources + (long long)row * COMMAND_WORDS, payments, payment_capacity, error,
            mode);
        outcome[1] = error;
        outcome[2] = mode;
        return;
    }
    if (target_query == AQ_RESOLUTION_PAYMENT_RESOURCES) {
        ActionState payment_actions = actions;
        payment_actions.tracing = bool(tracing);
        query_resolution_payment_resources(payment_actions,
            query_requests + (long long)game * request_count * ANNOUNCEMENT_WORDS,
            query_players + game * request_count, query_outcomes + game * request_count * 3,
            query_mana_facts + (long long)game * request_count * 5, query_invoices + game * 43,
            query_invoices + game * 43 + 10, request_count);
        return;
    }
    if (target_query == AQ_LOCKED_ROUTE) {
        int error = 0, mode = header[H_MODE];
        outcome[0] = query_locked_route(actions, proposal, query_players[request_row],
            selected_sources[game * source_stride + source_offset], payments, payment_capacity,
            action_observations, error, mode);
        outcome[1] = error;
        outcome[2] = mode;
        return;
    }
    if (target_query == AQ_LOCKED_COMPLETE) {
        int error = 0, mode = header[H_MODE];
        outcome[0] = query_locked_completion(actions, proposal, query_players[request_row],
            selected_sources[game * source_stride + source_offset], payments, payment_capacity,
            error, mode);
        outcome[1] = error;
        outcome[2] = mode;
        return;
    }
    if (target_query == AQ_LOCKED_MANA_CONSUMPTION) {
        int error = 0, mode = header[H_MODE];
        bool accepted = query_locked_mana_consumption(actions, proposal, query_players[request_row],
            selected_sources[game * source_stride + source_offset], error, mode,
            query_mana_facts +
                row * (7 + MANA_TYPE_COUNT + RESTRICTED_MANA_LOTS * (RESTRICTED_LOT_WORDS + 1)));
        outcome[0] = accepted;
        outcome[1] = error;
        outcome[2] = mode;
        return;
    }
    if (mana_resources) {
        if (target_query == AQ_RESOLUTION_RESOURCES) {
            query_resolution_resources(actions,
                query_requests + game * request_count * ANNOUNCEMENT_WORDS,
                query_players + game * request_count, query_outcomes + game * request_count * 3,
                query_mana_facts + game * request_count * 5, query_invoices + game * 3,
                request_count);
            return;
        }
        query_mana_resources(actions, payments, payment_capacity, action_observations,
            query_requests + game * request_count * ANNOUNCEMENT_WORDS,
            query_players + game * request_count, query_outcomes + game * request_count * 3,
            query_mana_facts + game * request_count * 5, query_invoices + game * 3, request_count);
        return;
    }
    if (live_grants) {
        // A distinct transport: outcome0 is profile_index+1, error, current mode.
        // Enumerate provider registrations first, rather than proposing every
        // catalog grant for every object. The native lookup owns applicability.
        for (int output = 0; output < request_count; ++output) {
            int request_row = game * request_count + output;
            int *request = query_requests + request_row * ANNOUNCEMENT_WORDS;
            for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
                request[word] = 0;
            }
            query_players[request_row] = header[H_PRIORITY];
            query_outcomes[request_row * 3] = 0;
            query_outcomes[request_row * 3 + 1] = 0;
            query_outcomes[request_row * 3 + 2] = header[H_MODE];
        }
        int count = 0;
        for (int sub = 0; sub < header[H_SUBSCRIPTION_COUNT]; ++sub) {
            const int *provider = subscriptions + sub * SUB_WORDS;
            if (!provider[SUB_ENABLED] ||
                (provider[SUB_STATIC_RULE] != STATIC_ATTACHED_CREATURE_GRANTED_ACTIVATION &&
                    provider[SUB_STATIC_RULE] != STATIC_CONTROLLED_PLANESWALKERS_GRANTED_LOYALTY)) {
                continue;
            }
            for (int index = 0; index < activation_count; ++index) {
                const int *profile = activations + index * ACTIVATION_WORDS;
                if (!profile[ACTIVATION_IMPLEMENTED] || profile[ACTIVATION_MANA] ||
                    profile[ACTIVATION_DEFINITION] != provider[SUB_DEFINITION] ||
                    profile[ACTIVATION_GRANTING_ABILITY] != provider[SUB_ABILITY] ||
                    profile[ACTIVATION_ABILITY] != provider[SUB_STATIC_VALUE]) {
                    continue;
                }
                for (int recipient = 1; recipient < slots; ++recipient) {
                    const int *object = objects + recipient * OBJECT_WORDS;
                    if (object[F_ZONE] != Z_BATTLEFIELD || object[F_INCARNATION] <= 0 ||
                        (object[F_CONTROLLER] >= 0 && object[F_CONTROLLER] != header[H_PRIORITY])) {
                        continue;
                    }
                    int lookup_error = 0;
                    const int *actual = lookup_activated_ability(actions, recipient,
                        profile[ACTIVATION_ABILITY], header[H_PRIORITY], lookup_error);
                    if (lookup_error) {
                        query_outcomes[game * request_count * 3 + 1] = lookup_error;
                    }
                    if (actual != profile) {
                        continue;
                    }
                    bool duplicate = false;
                    for (int previous = 0; previous < count; ++previous) {
                        int request_row = game * request_count + previous;
                        duplicate |= query_requests[request_row * ANNOUNCEMENT_WORDS + ANN_SLOT] ==
                                         recipient &&
                                     query_outcomes[request_row * 3] == index + 1;
                    }
                    if (duplicate) {
                        continue;
                    }
                    if (count == request_count) {
                        query_outcomes[game * request_count * 3 + 1] = ERR_CAPACITY;
                        return;
                    }
                    int request_row = game * request_count + count++;
                    int *request = query_requests + request_row * ANNOUNCEMENT_WORDS;
                    request[ANN_KIND] = ANN_KIND_ACTIVATE;
                    request[ANN_SLOT] = recipient;
                    request[ANN_INCARNATION] = object[F_INCARNATION];
                    request[ANN_ABILITY] = profile[ACTIVATION_ABILITY];
                    request[ANN_MANA_CHOICE] = -1;
                    query_outcomes[request_row * 3] = index + 1;
                }
            }
        }
        return;
    }
    if (spell_cost_emission) {
        int capacity = query_count - 1;
        query_spell_cost_emission(actions,
            query_requests + game * request_count * ANNOUNCEMENT_WORDS,
            query_players + game * request_count, asked, request_count, capacity,
            query_mana_facts + game * capacity * ANNOUNCEMENT_WORDS,
            query_outcomes + game * query_count * 3,
            query_invoices + game * capacity * (MANA_TYPE_COUNT + 3),
            query_outcomes + (game * query_count + capacity) * 3, payments, payment_capacity,
            action_observations);
        return;
    }
    int error = 0, mode = header[H_MODE];
    if (target_query == AQ_RESOLUTION_COST_ROUTE) {
        int resource_count = source_stride / ANNOUNCEMENT_WORDS;
        const int *route =
            selected_sources + game * source_stride + (row % resource_count) * ANNOUNCEMENT_WORDS;
        bool accepted = route[ANN_KIND] && query_resolution_cost_route(actions, proposal, route,
                                               query_players[request_row], error, mode);
        outcome[0] = accepted;
        outcome[1] = error;
        outcome[2] = mode;
        return;
    }
    if (target_query == AQ_SPELL_COST_ROUTE) {
        int resource_count = source_stride / ANNOUNCEMENT_WORDS;
        const int *route =
            selected_sources + game * source_stride + (row % resource_count) * ANNOUNCEMENT_WORDS;
        bool accepted = false;
        if (route[ANN_KIND]) {
            accepted = query_spell_cost_route(actions, proposal, route, query_players[request_row],
                payments, payment_capacity, action_observations, error, mode);
        }
        outcome[0] = accepted;
        outcome[1] = error;
        outcome[2] = mode;
        return;
    }
    if (target_query == AQ_SPELL_COST_COMPONENT) {
        int request[ANNOUNCEMENT_WORDS];
        for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
            request[word] = proposal[word];
        }
        bool accepted = query_spell_cost_completion(actions, request, query_players[request_row],
            payments, payment_capacity, action_observations, query_staged[request_row],
            selected_sources[game * source_stride + source_offset + 1], row % query_count, error,
            mode, capture_invoices ? query_invoices + row * (MANA_TYPE_COUNT + 3) : nullptr);
        if (accepted) {
            for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
                query_choices[row * ANNOUNCEMENT_WORDS + word] = request[word];
            }
        }
        outcome[0] = accepted;
        outcome[1] = error;
        outcome[2] = mode;
        return;
    }
    bool cast_admission =
        target_query == AQ_TARGETS_ADMISSION || target_query == AQ_PARTICIPANT_ADMISSION;
    if ((cast_admission || target_query == AQ_CAST_TARGET_COMPONENT) &&
        proposal[ANN_KIND] == ANN_KIND_CAST) {
        int request[ANNOUNCEMENT_WORDS];
        for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
            request[word] = proposal[word];
        }
        int frozen = 0, role = -1;
        if (source_stride &&
            (target_query == AQ_CAST_TARGET_COMPONENT ||
                selected_sources[game * source_stride + source_offset] == row % query_count)) {
            frozen = selected_sources[game * source_stride + source_offset + 2];
        }
        if (target_query == AQ_CAST_TARGET_COMPONENT) {
            role = selected_sources[game * source_stride + source_offset + 1];
        }
        bool accepted = query_cast_target_completion(actions, request, query_players[request_row],
            payments, payment_capacity, action_observations, query_staged[request_row], frozen,
            role, row % query_count, error, mode,
            capture_invoices ? query_invoices + row * (MANA_TYPE_COUNT + 3) : nullptr);
        if (accepted && cast_admission) {
            for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
                proposal[word] = request[word];
            }
        }
        outcome[0] = accepted;
        outcome[1] = error;
        outcome[2] = mode;
        return;
    }
    // ACTIVATE retains the existing independent primary/secondary behavior.
    if (target_query == AQ_CAST_TARGET_COMPONENT) {
        target_query = AQ_TARGETS_CHOICE;
    }
    int request[ANNOUNCEMENT_WORDS];
    for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
        request[word] = proposal[word];
    }
    if (target_query == AQ_SELECTED_MOVEMENT_CHOICE) {
        // This is a complete-announcement query, not an eligibility shortcut.
        // The native movement-cost validators retain their union-word authority.
        int candidate = row % query_count;
        request[ANN_SACRIFICE_SLOT] = candidate;
        request[ANN_SACRIFICE_INCARNATION] = objects[candidate * OBJECT_WORDS + F_INCARNATION];
    }
    if (target_query == AQ_SELECTED_DISCARD_CHOICE) {
        int candidate = row % query_count;
        request[ANN_DISCARD_SLOT] = candidate;
        request[ANN_DISCARD_INCARNATION] = objects[candidate * OBJECT_WORDS + F_INCARNATION];
    }
    if (target_query == AQ_SELECTED_TAP_FIRST_CHOICE) {
        int candidate = row % query_count;
        // Root admission supplies an actual complete distinct pair. If varying
        // the first member collides with its second, borrow the other member as
        // an existence witness only; the model still chooses its second later.
        if (candidate == request[ANN_TAP_SECOND_SLOT]) {
            request[ANN_TAP_SECOND_SLOT] = request[ANN_TAP_FIRST_SLOT];
            request[ANN_TAP_SECOND_INCARNATION] = request[ANN_TAP_FIRST_INCARNATION];
        }
        request[ANN_TAP_FIRST_SLOT] = candidate;
        request[ANN_TAP_FIRST_INCARNATION] = objects[candidate * OBJECT_WORDS + F_INCARNATION];
    }
    if (target_query == AQ_SELECTED_TAP_SECOND_CHOICE) {
        int candidate = row % query_count;
        request[ANN_TAP_SECOND_SLOT] = candidate;
        request[ANN_TAP_SECOND_INCARNATION] = objects[candidate * OBJECT_WORDS + F_INCARNATION];
    }
    bool scan = false, scan_secondary = false, scan_movement = false, minimum_generic = false;
    if (component == 2) {
        request[ANN_CHOSEN_X] = row % query_count;
    }
    int selected_discard = 0;
    const int *tap_profile = nullptr;
    bool admission =
        target_query == AQ_TARGETS_ADMISSION || target_query == AQ_PARTICIPANT_ADMISSION;
    if ((admission || target_query == AQ_TARGETS_CHOICE ||
            target_query == AQ_ACTIVATION_COMPONENT) &&
        request[ANN_KIND] == ANN_KIND_ACTIVATE) {
        int source = request[ANN_SLOT];
        if (source > 0 && source < slots) {
            int lookup_error = 0;
            const int *profile = lookup_activated_ability(
                actions, source, request[ANN_ABILITY], query_players[request_row], lookup_error);
            if (profile) {
                // This query certifies a complete ordinary announcement.
                scan = (admission || component == 2) && profile[ACTIVATION_TARGET_FILTER] != 0;
                scan_secondary = profile[ACTIVATION_SECONDARY_TARGET_FILTER] != 0 &&
                                 (admission || target_query == AQ_TARGETS_CHOICE || component == 0);
                // This maintained cost shape changes generic mana only. Colored
                // and unit-hybrid requirements are invariant across targets, so
                // the minimum native-valid generic invoice proves existential
                // affordability. It never dictates the model-selected target.
                minimum_generic = capture_invoices && query_staged[request_row] && scan &&
                                  profile[ACTIVATION_TARGET_COUNTER_FIELD] == F_COUNTERS &&
                                  profile[ACTIVATION_TARGET_COUNTER_REDUCTION] > 0;
                if (target_query == AQ_PARTICIPANT_ADMISSION) {
                    selected_discard = profile[ACTIVATION_SELECTED_DISCARD];
                    if (profile[ACTIVATION_SELECTED_TAP_TYPES] ||
                        profile[ACTIVATION_SELECTED_TAP_COUNT]) {
                        tap_profile = profile;
                    }
                }
                scan_movement = target_query == AQ_PARTICIPANT_ADMISSION &&
                                (profile[ACTIVATION_SELECTED_SACRIFICE_TYPES] ||
                                    profile[ACTIVATION_SELECTED_OTHER_GRAVEYARD_CREATURE_EXILE]) &&
                                !profile[ACTIVATION_TARGET_FILTER] &&
                                !profile[ACTIVATION_SECONDARY_TARGET_FILTER];
            }
        }
    }
    bool accepted = false;
    int uncertain_error = 0, uncertain_mode = header[H_MODE];
    if (selected_discard) {
        bool participant = false;
        for (int candidate = 0; candidate < slots; ++candidate) {
            request[ANN_DISCARD_SLOT] = candidate;
            request[ANN_DISCARD_INCARNATION] = objects[candidate * OBJECT_WORDS + F_INCARNATION];
            participant = query_selected_discard_participant(
                actions, selected_discard, request, query_players[request_row], error, mode);
            if (participant) {
                break;
            }
            if ((error && error != ERR_COMMAND && error != ERR_STALE) ||
                (!error && mode != header[H_MODE])) {
                uncertain_error = error;
                uncertain_mode = mode;
            }
        }
        if (!participant) {
            outcome[0] = 0;
            bool uncertain = uncertain_error || uncertain_mode != header[H_MODE];
            outcome[1] = uncertain ? uncertain_error : error;
            outcome[2] = uncertain ? uncertain_mode : mode;
            if (capture_invoices) {
                int *invoice = query_invoices + row * (MANA_TYPE_COUNT + 3);
                for (int word = 0; word < MANA_TYPE_COUNT + 3; ++word) {
                    invoice[word] = 0;
                }
                invoice[0] = -1;
            }
            return;
        }
    }
    if (tap_profile) {
        int participants[2] = {}, found = 0;
        for (int candidate = 0; candidate < slots && found < 2; ++candidate) {
            bool participant = query_selected_tap_participant(actions, request[ANN_SLOT],
                tap_profile, candidate, objects[candidate * OBJECT_WORDS + F_INCARNATION], request,
                query_players[request_row], payments, payment_capacity, error, mode);
            if (participant) {
                participants[found++] = candidate;
            } else if ((error && error != ERR_COMMAND && error != ERR_STALE) ||
                       (!error && mode != header[H_MODE])) {
                uncertain_error = error;
                uncertain_mode = mode;
            }
        }
        if (found < 2) {
            bool uncertain = uncertain_error || uncertain_mode != header[H_MODE];
            outcome[0] = 0;
            // A single known eligible member does not pay a two-member cost.
            outcome[1] = uncertain ? uncertain_error : ERR_COMMAND;
            outcome[2] = uncertain ? uncertain_mode : M_ERROR;
            if (capture_invoices) {
                int *invoice = query_invoices + row * (MANA_TYPE_COUNT + 3);
                for (int word = 0; word < MANA_TYPE_COUNT + 3; ++word) {
                    invoice[word] = 0;
                }
                invoice[0] = -1;
            }
            return;
        }
        request[ANN_TAP_FIRST_SLOT] = participants[0];
        request[ANN_TAP_FIRST_INCARNATION] =
            objects[participants[0] * OBJECT_WORDS + F_INCARNATION];
        request[ANN_TAP_SECOND_SLOT] = participants[1];
        request[ANN_TAP_SECOND_INCARNATION] =
            objects[participants[1] * OBJECT_WORDS + F_INCARNATION];
    }
    // Admission searches for a native-legal target only. Staged spell queries
    // still need an independent complete payment witness. Ordinary activation
    // queries certify full completion here; the command revalidates everything.
    // Additional costs, secondary targets and variable profiles remain separate.
    int best_invoice[MANA_TYPE_COUNT + 3], best_target = 0, best_incarnation = 0;
    bool found_minimum = false;
    int choices = scan_movement ? slots : scan ? slots + PLAYER_COUNT : 1;
    for (int choice = 0; choice < choices; ++choice) {
        if (scan_movement) {
            request[ANN_SACRIFICE_SLOT] = choice;
            request[ANN_SACRIFICE_INCARNATION] = objects[choice * OBJECT_WORDS + F_INCARNATION];
        }
        if (scan || target_query == AQ_TARGETS_CHOICE || component == 0) {
            int candidate =
                target_query == AQ_TARGETS_CHOICE || component == 0 ? row % query_count : choice;
            int target =
                candidate < slots ? candidate : TARGET_SELECTION_PLAYER0 - (candidate - slots);
            if (target > 0 && !objects[target * OBJECT_WORDS + F_INCARNATION]) {
                continue;
            }
            request[ANN_TARGET] = target;
            request[ANN_TARGET_INCARNATION] =
                target > 0 ? objects[target * OBJECT_WORDS + F_INCARNATION] : 0;
        }
        if (component == 1) {
            int candidate = row % query_count;
            request[ANN_SECONDARY_TARGET] =
                candidate < slots ? candidate : TARGET_SELECTION_PLAYER0 - (candidate - slots);
            request[ANN_SECONDARY_TARGET_INCARNATION] =
                candidate > 0 && candidate < slots
                    ? objects[candidate * OBJECT_WORDS + F_INCARNATION]
                    : 0;
        }
        int second_choices = scan_secondary ? slots + PLAYER_COUNT : 1;
        for (int second = 0; second < second_choices; ++second) {
            if (scan_secondary) {
                // Witness order is private: try the two player operands before
                // object slots, without changing physical model-choice indices.
                int candidate = second < PLAYER_COUNT ? slots + second : second - PLAYER_COUNT;
                request[ANN_SECONDARY_TARGET] =
                    candidate < slots ? candidate : TARGET_SELECTION_PLAYER0 - (candidate - slots);
                request[ANN_SECONDARY_TARGET_INCARNATION] =
                    candidate > 0 && candidate < slots
                        ? objects[candidate * OBJECT_WORDS + F_INCARNATION]
                        : 0;
            }
            accepted = capture_mana == 2
                           ? query_announcement_consumption(actions, request,
                                 query_players[request_row], payments, payment_capacity,
                                 action_observations, query_staged[request_row], error, mode,
                                 query_mana_facts +
                                     row * (7 + MANA_TYPE_COUNT +
                                               RESTRICTED_MANA_LOTS * (RESTRICTED_LOT_WORDS + 1)))
                       : capture_mana == 1
                           ? query_mana_activation(actions, request, query_players[request_row],
                                 payments, payment_capacity, action_observations, error, mode,
                                 query_mana_facts + row * 5)
                       : capture_invoices
                           ? query_announcement_invoice(actions, request,
                                 query_players[request_row], payments, payment_capacity,
                                 action_observations, query_staged[request_row], error, mode,
                                 query_invoices + row * (MANA_TYPE_COUNT + 3))
                           : query_announcement(actions, request, query_players[request_row],
                                 payments, payment_capacity, action_observations,
                                 query_staged[request_row], error, mode);
            if (accepted) {
                if (minimum_generic) {
                    const int *invoice = query_invoices + row * (MANA_TYPE_COUNT + 3);
                    if (!found_minimum || invoice[0] < best_invoice[0]) {
                        for (int word = 0; word < MANA_TYPE_COUNT + 3; ++word) {
                            best_invoice[word] = invoice[word];
                        }
                        best_target = request[ANN_TARGET];
                        best_incarnation = request[ANN_TARGET_INCARNATION];
                    }
                    found_minimum = true;
                    continue;
                }
                if (tap_profile) {
                    proposal[ANN_TAP_FIRST_SLOT] = request[ANN_TAP_FIRST_SLOT];
                    proposal[ANN_TAP_FIRST_INCARNATION] = request[ANN_TAP_FIRST_INCARNATION];
                    proposal[ANN_TAP_SECOND_SLOT] = request[ANN_TAP_SECOND_SLOT];
                    proposal[ANN_TAP_SECOND_INCARNATION] = request[ANN_TAP_SECOND_INCARNATION];
                }
                if (selected_discard) {
                    proposal[ANN_DISCARD_SLOT] = request[ANN_DISCARD_SLOT];
                    proposal[ANN_DISCARD_INCARNATION] = request[ANN_DISCARD_INCARNATION];
                }
                if (scan_movement) {
                    proposal[ANN_SACRIFICE_SLOT] = request[ANN_SACRIFICE_SLOT];
                    proposal[ANN_SACRIFICE_INCARNATION] = request[ANN_SACRIFICE_INCARNATION];
                }
                if (scan && admission) {
                    proposal[ANN_TARGET] = request[ANN_TARGET];
                    proposal[ANN_TARGET_INCARNATION] = request[ANN_TARGET_INCARNATION];
                }
                if (scan_secondary && admission) {
                    proposal[ANN_SECONDARY_TARGET] = request[ANN_SECONDARY_TARGET];
                    proposal[ANN_SECONDARY_TARGET_INCARNATION] =
                        request[ANN_SECONDARY_TARGET_INCARNATION];
                }
                break;
            }
            if ((error && error != ERR_COMMAND && error != ERR_STALE) ||
                (!error && mode != header[H_MODE])) {
                uncertain_error = error;
                uncertain_mode = mode;
            }
        }
        if (accepted && !minimum_generic) {
            break;
        }
    }
    if (found_minimum) {
        accepted = true;
        error = 0;
        mode = header[H_MODE];
        proposal[ANN_TARGET] = best_target;
        proposal[ANN_TARGET_INCARNATION] = best_incarnation;
        for (int word = 0; word < MANA_TYPE_COUNT + 3; ++word) {
            query_invoices[row * (MANA_TYPE_COUNT + 3) + word] = best_invoice[word];
        }
    }
    if (!accepted && (uncertain_error || uncertain_mode != header[H_MODE])) {
        error = uncertain_error;
        mode = uncertain_mode;
    }
    outcome[0] = accepted;
    outcome[1] = error;
    outcome[2] = mode;
}
