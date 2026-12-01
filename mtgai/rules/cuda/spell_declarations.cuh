// Read-only declaration catalogue. Output row indices are the maintained
// SPELL_MODE indices, never model ordinals or physical source slots.
extern "C" __global__ void rules_query_spell_declarations(int *all_headers, int *all_objects,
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
    const int *work_budgets, const int *query_requests, const int *query_players,
    const bool *query_staged, int *query_candidates, int *query_invoices, int *query_sources) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    int *header = all_headers + game * HEADER_WORDS;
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
    const int *proposal = query_requests + game * ANNOUNCEMENT_WORDS;
    int *source = query_sources + game * 8;
    for (int word = 0; word < 8; ++word) {
        source[word] = 0;
    }
    source[7] = header[H_MODE];
    int slot = proposal[ANN_SLOT];
    if (slot > 0 && slot < slots) {
        const int *object = objects + slot * OBJECT_WORDS;
        source[1] = object[F_DEFINITION];
        source[2] = object[F_INCARNATION];
        source[3] = object[F_OWNER];
    }
    // Unused, wrong-kind and targeted exclusions are capability states. They
    // assert no MTG legality and never silently become a forced first choice.
    source[0] = !proposal[ANN_KIND] ? 0 : proposal[ANN_KIND] != ANN_KIND_CAST ? 3 : 2;
    int request[ANNOUNCEMENT_WORDS];
    for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
        request[word] = proposal[word];
    }
    for (int index = 0; index < spell_mode_count; ++index) {
        const int *declaration = spell_modes + index * SPELL_MODE_WORDS;
        int *candidate = query_candidates + ((long long)game * spell_mode_count + index) * 7;
        int *invoice =
            query_invoices + ((long long)game * spell_mode_count + index) * (MANA_TYPE_COUNT + 3);
        for (int word = 0; word < 7; ++word) {
            candidate[word] = 0;
        }
        candidate[6] = header[H_MODE];
        for (int word = 0; word < MANA_TYPE_COUNT + 3; ++word) {
            invoice[word] = 0;
        }
        invoice[0] = -1;
        if (proposal[ANN_KIND] != ANN_KIND_CAST || slot <= 0 || slot >= slots ||
            !spell_declaration_matches(declaration, source[1])) {
            continue;
        }
        source[0] = 1;
        ++source[4];
        candidate[1] = declaration[SPELL_MODE_SELECTION];
        candidate[2] = declaration[SPELL_MODE_SELECTED_MODES];
        candidate[3] = declaration[SPELL_MODE_ABILITY];
        bool targeted = !spell_declaration_untargeted(declaration);
        candidate[0] = targeted ? 1 : 2;
        if (targeted) {
            continue;
        }
        request[ANN_ABILITY] = declaration[SPELL_MODE_SELECTION];
        int error = 0, mode = header[H_MODE];
        bool accepted =
            query_staged[game]
                ? query_announcement_invoice(actions, request, query_players[game], payments,
                      payment_capacity, action_observations, true, error, mode, invoice)
                : query_announcement(actions, request, query_players[game], payments,
                      payment_capacity, action_observations, false, error, mode);
        candidate[4] = accepted;
        candidate[5] = error;
        candidate[6] = mode;
    }
    if (source[0] == 2) {
        // No modal identity can be invented for an unknown printing. Preserve
        // native stale/observation/error semantics using the untouched proposal.
        int error = 0, mode = header[H_MODE];
        source[5] = query_announcement(actions, proposal, query_players[game], payments,
            payment_capacity, action_observations, query_staged[game], error, mode);
        source[6] = error;
        source[7] = mode;
    }
}
