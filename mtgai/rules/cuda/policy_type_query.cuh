// The existing ordinary CREATURE_TYPE consumer has verified header-only writes.
// Guard that exact branch before invoking it on a fresh diagnostic header. If
// that contract changes, read-only tests must fail; never write-and-rollback.
__device__ int query_creature_type_answer(const ActionState &state, const int *command) {
    if (state.header[H_CHOICE_KIND] != CHOICE_KIND_CREATURE_TYPE ||
        state.header[H_STACK_COUNT] <= 0 || state.header[H_STACK_COUNT] > QUEUE) {
        return ERR_COMMAND;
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
    apply_resolution_answer(query, command);
    return header[H_ERROR] ? header[H_ERROR]
           : header[H_MODE] == M_RESOLVE &&
                   header[H_CHOICE_ANSWER] == command[RESOLUTION_CHOICE_CMD_VALUE]
               ? 0
               : ERR_COMMAND;
}

// Private exact full signature; defaults belong only to the maintained body.
__device__ int movable_matching_permanent(const EffectState &state, int slot, int types,
    bool destroy, int excluded_type, int mana_value_bound);

extern "C" __global__ void rules_policy_creature_type_query(int *all_headers, int *all_objects,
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
    const int *work_budgets, int *all_domains) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    int *domain = all_domains + (long long)game * TYPE_QUERY_WORDS;
    for (int word = 0; word < TYPE_QUERY_WORDS; ++word) {
        domain[word] = -1;
    }
    const int *live_header = all_headers + game * HEADER_WORDS;
    int kind = live_header[H_CHOICE_KIND];
    domain[TYPE_QUERY_KIND] = 0;
    domain[TYPE_QUERY_ERROR] = 0;
    domain[TYPE_QUERY_COUNT] = 0;
    domain[TYPE_QUERY_QUOTIENT] = 0;
    if (live_header[H_MODE] != M_OBJECT_CHOICE || kind != CHOICE_KIND_CREATURE_TYPE) {
        return;
    }
    domain[TYPE_QUERY_KIND] = kind;
    // These checks classify malformed pending envelopes, not MTG illegality.
    if (live_header[H_ERROR] || live_header[H_STACK_COUNT] <= 0 ||
        live_header[H_STACK_COUNT] > QUEUE || live_header[H_CHOICE_PLAYER] < 0 ||
        live_header[H_CHOICE_PLAYER] >= PLAYER_COUNT) {
        domain[TYPE_QUERY_ERROR] = live_header[H_ERROR] ? live_header[H_ERROR] : ERR_COMMAND;
        return;
    }
    // Ordinary type admission runs on a private diagnostic header. Victim
    // membership below uses the maintained pure current-characteristic helper.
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
    int *logs = nullptr;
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
    int pc = header[H_PC];
    const int *frame = stack + (header[H_STACK_COUNT] - 1) * FRAME_WORDS;
    if (pc < 0 || pc >= program_count || header[H_CHOICE_ANSWER] != -1 ||
        header[H_CHOICE_REQUEST] <= 0 || frame[FR_INSTANCE] != header[H_CHOICE_FRAME] ||
        frame[FR_CONTROLLER] != header[H_CHOICE_PLAYER] ||
        programs[pc * PROGRAM_WORDS] != OP_CHOOSE_CREATURE_TYPE) {
        domain[TYPE_QUERY_ERROR] = ERR_STALE;
        return;
    }
    int command[COMMAND_WORDS] = {
        CMD_CHOOSE_RESOLUTION, 0, header[H_CHOICE_PLAYER], header[H_CHOICE_REQUEST], 0};
    for (int index = 0; index < CREATURE_TYPE_ID_COUNT; ++index) {
        command[RESOLUTION_CHOICE_CMD_VALUE] = CREATURE_TYPE_ID_FIRST + index;
        int error = query_creature_type_answer(actions, command);
        if (error) {
            domain[TYPE_QUERY_ERROR] = error;
            return;
        }
        domain[TYPE_QUERY_REPRESENTATIVES + index] = CREATURE_TYPE_ID_FIRST + index;
        domain[TYPE_QUERY_CLASSES + index] = index;
    }
    // Identity classes are a complete fallback, not omitted/illegal choices.
    domain[TYPE_QUERY_COUNT] = CREATURE_TYPE_ID_COUNT;
    bool proof = pc >= 0 && pc <= program_count - 3 && frame[FR_PROGRAM] == pc &&
                 programs[pc * PROGRAM_WORDS] == OP_CHOOSE_CREATURE_TYPE &&
                 !programs[pc * PROGRAM_WORDS + 1] && !programs[pc * PROGRAM_WORDS + 2] &&
                 programs[(pc + 1) * PROGRAM_WORDS] == OP_DESTROY_EXCEPT_CHOSEN_CREATURE_TYPE &&
                 !programs[(pc + 1) * PROGRAM_WORDS + 1] &&
                 !programs[(pc + 1) * PROGRAM_WORDS + 2] &&
                 programs[(pc + 2) * PROGRAM_WORDS] == OP_END &&
                 !programs[(pc + 2) * PROGRAM_WORDS + 1] && !programs[(pc + 2) * PROGRAM_WORDS + 2];
    if (!proof) {
        return;
    }
    // Current CHOOSE consumer has header-only side effects and no event;
    // this exact tail overwrites H_VALUE with victim count before movement.
    // Thus equality of native victim vectors preserves the remaining behavior.
    EffectState effect = {header, objects, events, stack, mana, stats, effects, look_history, slots,
        nullptr, false, &actions, pending};
    int *membership = domain + TYPE_QUERY_MEMBERSHIP;
    const int words = (TYPE_QUERY_SLOTS + 31) / 32;
    if (slots > TYPE_QUERY_SLOTS) {
        return;
    }
    for (int index = 0; index < CREATURE_TYPE_ID_COUNT; ++index) {
        for (int word = 0; word < words; ++word) {
            membership[index * words + word] = 0;
        }
        for (int slot = 1; slot < slots; ++slot) {
            int victim = movable_matching_permanent(
                effect, slot, TYPE_CREATURE, true, CREATURE_TYPE_ID_FIRST + index, 0);
            if (victim < 0) {
                // Unknown effect facts prevent quotient proof, not legal type choice.
                return;
            }
            if (victim) {
                membership[index * words + slot / 32] |= int(1u << (slot % 32));
            }
        }
    }
    int classes = 0;
    for (int index = 0; index < CREATURE_TYPE_ID_COUNT; ++index) {
        int same = -1;
        for (int c = 0; c < classes; ++c) {
            int representative = domain[TYPE_QUERY_REPRESENTATIVES + c] - CREATURE_TYPE_ID_FIRST;
            bool equal = true;
            for (int word = 0; word < words; ++word) {
                equal &=
                    membership[index * words + word] == membership[representative * words + word];
            }
            if (equal) {
                same = c;
                break;
            }
        }
        if (same < 0) {
            same = classes++;
            domain[TYPE_QUERY_REPRESENTATIVES + same] = CREATURE_TYPE_ID_FIRST + index;
        }
        domain[TYPE_QUERY_CLASSES + index] = same;
    }
    domain[TYPE_QUERY_COUNT] = classes;
    domain[TYPE_QUERY_QUOTIENT] = 1;
}
