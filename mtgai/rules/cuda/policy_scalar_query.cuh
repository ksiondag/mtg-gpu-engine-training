// Pure pending-envelope facts for policy projection. Membership uses the same
// grouped-card predicate as the resolver; no choice, reveal, or movement occurs.
__device__ int preflight_grouped_discard_facts(const ActionState &state, int program_count,
    int &remaining, int &prior_count, int &prior_nonland, int &first) {
    const int *h = state.header;
    int pc = h[H_PC];
    if (h[H_MODE] != M_OBJECT_CHOICE || h[H_CHOICE_KIND] != CHOICE_KIND_GROUPED_DISCARD ||
        h[H_STACK_COUNT] <= 0 || h[H_STACK_COUNT] > QUEUE || pc < 0 || pc >= program_count ||
        h[H_CHOICE_REQUEST] <= 0 || h[H_CHOICE_ANSWER] != -1) {
        return ERR_STALE;
    }
    const int *frame = state.stack + (h[H_STACK_COUNT] - 1) * FRAME_WORDS;
    int opcode = state.programs[pc * PROGRAM_WORDS + P_OPCODE];
    int amount = state.programs[pc * PROGRAM_WORDS + 1];
    bool physical = opcode == OP_DISCARD_OPPONENT_GROUP;
    int player = physical ? 1 - frame[FR_CONTROLLER] : frame[FR_CONTROLLER];
    if ((opcode != OP_DISCARD_CONTROLLER_GROUP && !physical) || amount < 1 || amount > 2 ||
        player < 0 || player >= PLAYER_COUNT || h[H_CHOICE_PLAYER] != player ||
        frame[FR_INSTANCE] != h[H_CHOICE_FRAME] || frame[FR_SOURCE] != h[H_CHOICE_SUBJECT] ||
        frame[FR_INCARNATION] != h[H_CHOICE_SUBJECT_INCARNATION]) {
        return ERR_STALE;
    }
    first = frame[GROUP_CHOICE_FIRST_SLOT];
    int incarnation = frame[GROUP_CHOICE_FIRST_INCARNATION];
    if (first < 0 || first >= state.slots || (!first && incarnation) ||
        (first && (amount != 2 || !group_discard_member(state, first, player, physical) ||
                      state.objects[first * OBJECT_WORDS + F_INCARNATION] != incarnation))) {
        return ERR_STALE;
    }
    int hand = 0;
    for (int slot = 1; slot < state.slots; ++slot) {
        const int *object = state.objects + slot * OBJECT_WORDS;
        if (physical && hand_card(state, slot, player) &&
            (object[F_TOKEN] < 0 || object[F_SPELL_COPY] < 0)) {
            return ERR_UNKNOWN;
        }
        bool member = group_discard_member(state, slot, player, physical);
        hand += member;
        int expected = member && slot != first ? object[F_INCARNATION] : 0;
        if (state.choice_options[slot] != expected || (member && object[F_INCARNATION] <= 0)) {
            return ERR_STALE;
        }
    }
    prior_count = first ? 1 : 0;
    remaining = min(amount, hand) - prior_count;
    if (remaining <= 0) {
        return ERR_STALE;
    }
    prior_nonland = 0;
    if (first) {
        const int *object = state.objects + first * OBJECT_WORDS;
        // Match the resolver's public-card classification on this already known
        // hand face. Never consume a queued future public-move observation.
        if (object[F_DEFINITION] <= 0) {
            return ERR_UNKNOWN;
        }
        int borrowed[OBJECT_WORDS];
        for (int word = 0; word < OBJECT_WORDS; ++word) {
            borrowed[word] = object[word];
        }
        borrowed[F_PRINTED_DEFINITION] = object[F_DEFINITION];
        int types = current_public_card_types(borrowed, state.stats + first * STAT_WORDS,
            {state.definitions, state.definition_count, state.colors, state.search_definitions,
                state.search_definition_count});
        if (types < 0) {
            return ERR_UNKNOWN;
        }
        prior_nonland = !(types & TYPE_LAND);
    }
    return 0;
}

// Pending scalar answer domains only, in a dedicated six-word derived row.
// Combat and other peer-game services retain their independent scratch storage.
// No allocation, enqueue, effect execution, or mutation of borrowed world views.
extern "C" __global__ void rules_policy_scalar_query(int *all_headers, int *all_objects,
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
    int *domain = all_domains + game * SCALAR_DOMAIN_WORDS;
    for (int word = 0; word < SCALAR_DOMAIN_WORDS; ++word) {
        domain[word] = 0;
    }
    const int *live_header = all_headers + game * HEADER_WORDS;
    int kind = live_header[H_CHOICE_KIND];
    if (live_header[H_MODE] != M_OBJECT_CHOICE ||
        (kind != CHOICE_KIND_KEYWORD && kind != CHOICE_KIND_MANA_COLOR &&
            kind != CHOICE_KIND_OPTIONAL_LIFE_PAYMENT && kind != CHOICE_KIND_LIBRARY_PLACEMENT &&
            kind != CHOICE_KIND_COUNTER_REMOVAL && kind != CHOICE_KIND_PROLIFERATE &&
            kind != CHOICE_KIND_GROUPED_DISCARD && !policy_outside_kind(kind))) {
        return;
    }
    domain[SCALAR_DOMAIN_KIND] = kind;
    // These checks classify malformed pending envelopes, not MTG illegality.
    if (live_header[H_ERROR] || live_header[H_STACK_COUNT] <= 0 ||
        live_header[H_STACK_COUNT] > QUEUE || live_header[H_CHOICE_PLAYER] < 0 ||
        live_header[H_CHOICE_PLAYER] >= PLAYER_COUNT) {
        domain[SCALAR_DOMAIN_ERROR] = live_header[H_ERROR] ? live_header[H_ERROR] : ERR_COMMAND;
        return;
    }
    // The called preflights are pure; the mana service owns its local
    // diagnostic header and restricted-lot copies, shared with its consumer.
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
    if (policy_outside_kind(kind)) {
        domain[SCALAR_DOMAIN_ERROR] = policy_outside_query(actions, domain, program_count);
        return;
    }
    int command[COMMAND_WORDS] = {
        CMD_CHOOSE_RESOLUTION, 0, header[H_CHOICE_PLAYER], header[H_CHOICE_REQUEST], 0};
    if (kind == CHOICE_KIND_GROUPED_DISCARD) {
        int remaining = 0, prior_count = 0, prior_nonland = 0, first = 0;
        int error = preflight_grouped_discard_facts(
            actions, program_count, remaining, prior_count, prior_nonland, first);
        domain[SCALAR_DOMAIN_ERROR] = error;
        if (!error) {
            domain[SCALAR_DOMAIN_MASK] = remaining;
            domain[SCALAR_DOMAIN_AMOUNT] = prior_count;
            domain[SCALAR_DOMAIN_RESTRICTION] = prior_nonland;
            domain[SCALAR_DOMAIN_RED_BONUS] = first;
        }
        return;
    }
    if (kind == CHOICE_KIND_PROLIFERATE) {
        const int *frame = stack + (header[H_STACK_COUNT] - 1) * FRAME_WORDS;
        int pc = header[H_PC];
        if (pc < 0 || pc >= program_count || header[H_CHOICE_REQUEST] <= 0 ||
            header[H_CHOICE_ANSWER] != -1 || header[H_CHOICE_SLOT] ||
            frame[FR_INSTANCE] != header[H_CHOICE_FRAME] ||
            frame[FR_CONTROLLER] != header[H_CHOICE_PLAYER] || header[H_CHOICE_SUBJECT] ||
            header[H_CHOICE_SUBJECT_INCARNATION] || frame[GROUP_CHOICE_FIRST_SLOT] <= 0 ||
            programs[pc * PROGRAM_WORDS + P_OPCODE] !=
                OP_PROLIFERATE_CONTROLLED_PLANESWALKER_TYPES) {
            domain[SCALAR_DOMAIN_ERROR] = ERR_STALE;
            return;
        }
        int error = preflight_proliferate_answer(actions, command);
        if (error) {
            domain[SCALAR_DOMAIN_ERROR] = error;
            return;
        }
        int selected = 0;
        for (int slot = 1; slot < slots; ++slot) {
            if (target_options[slot] < 0) {
                ++selected;
            } else if (target_options[slot] > 0) {
                command[RESOLUTION_CHOICE_CMD_VALUE] = slot;
                error = preflight_proliferate_answer(actions, command);
                if (error) {
                    domain[SCALAR_DOMAIN_ERROR] = error;
                    return;
                }
            }
        }
        int players = 0;
        for (int player = 0; player < PLAYER_COUNT; ++player) {
            command[RESOLUTION_CHOICE_CMD_VALUE] = -player - 1;
            if (!preflight_proliferate_answer(actions, command)) {
                players |= 1 << player;
            }
        }
        domain[SCALAR_DOMAIN_MASK] = players;
        domain[SCALAR_DOMAIN_AMOUNT] = frame[GROUP_CHOICE_FIRST_SLOT];
        domain[SCALAR_DOMAIN_RESTRICTION] = selected;
        domain[SCALAR_DOMAIN_RED_BONUS] = frame[GROUP_CHOICE_FIRST_INCARNATION];
        return;
    }
    if (kind == CHOICE_KIND_COUNTER_REMOVAL) {
        const int *frame = stack + (header[H_STACK_COUNT] - 1) * FRAME_WORDS;
        int pc = header[H_PC];
        if (pc < 0 || pc >= program_count || header[H_CHOICE_ANSWER] != -1 ||
            header[H_CHOICE_REQUEST] <= 0 || frame[FR_INSTANCE] != header[H_CHOICE_FRAME] ||
            frame[FR_CONTROLLER] != header[H_CHOICE_PLAYER] ||
            frame[FR_TARGET] != header[H_CHOICE_SUBJECT] ||
            frame[FR_TARGET_INCARNATION] != header[H_CHOICE_SUBJECT_INCARNATION] ||
            programs[pc * PROGRAM_WORDS + P_OPCODE] != OP_REMOVE_TARGET_COUNTERS_UP_TO ||
            programs[pc * PROGRAM_WORDS + 1] != header[H_CHOICE_FILTER]) {
            domain[SCALAR_DOMAIN_ERROR] = ERR_STALE;
            return;
        }
        for (int index = 0; index < COUNTER_REMOVAL_CANDIDATES; ++index) {
            command[RESOLUTION_CHOICE_CMD_VALUE] = counter_removal_codes[index];
            int error = preflight_counter_removal_answer(actions, command);
            if (!error) {
                domain[2 + index / 32] |= int(1u << (index % 32));
            } else if (error != ERR_COMMAND) {
                domain[SCALAR_DOMAIN_ERROR] = error;
                for (int word = 2; word < SCALAR_DOMAIN_WORDS; ++word) {
                    domain[word] = 0;
                }
                return;
            }
        }
        // Zero is always a legal counter-removal answer for a valid known
        // subject. Unknown quantities cannot become an empty/zero-only menu.
        if (!(domain[2] & 1)) {
            domain[SCALAR_DOMAIN_ERROR] = ERR_UNKNOWN;
        }
        return;
    }
    if (kind == CHOICE_KIND_OPTIONAL_LIFE_PAYMENT || kind == CHOICE_KIND_LIBRARY_PLACEMENT) {
        const int *frame = stack + (header[H_STACK_COUNT] - 1) * FRAME_WORDS;
        int pc = header[H_PC];
        bool life = kind == CHOICE_KIND_OPTIONAL_LIFE_PAYMENT;
        if (pc < 0 || pc >= program_count || header[H_CHOICE_ANSWER] != -1 ||
            header[H_CHOICE_REQUEST] <= 0 || frame[FR_INSTANCE] != header[H_CHOICE_FRAME] ||
            programs[pc * PROGRAM_WORDS + P_OPCODE] !=
                (life ? OP_PAY_CONTROLLER_LIFE : OP_MOVE_TARGET_OWNER_LIBRARY) ||
            (life && (frame[FR_CONTROLLER] != header[H_CHOICE_PLAYER] || header[H_CHOICE_SUBJECT] ||
                         header[H_CHOICE_SUBJECT_INCARNATION])) ||
            (!life && (frame[FR_TARGET] != header[H_CHOICE_SUBJECT] ||
                          frame[FR_TARGET_INCARNATION] != header[H_CHOICE_SUBJECT_INCARNATION]))) {
            domain[SCALAR_DOMAIN_ERROR] = ERR_STALE;
            return;
        }
        if (!life && header[H_LIBRARY_REPLAY_REQUEST]) {
            // An unresolved recorded endpoint is observation work, not a
            // freely chosen autonomous branch. Preserve its separate adapter.
            domain[SCALAR_DOMAIN_ERROR] = ERR_UNSUPPORTED;
            return;
        }
        int error = preflight_resolution_scalar_answer(actions, command);
        if (error) {
            domain[SCALAR_DOMAIN_ERROR] = error;
            return;
        }
        if (life) {
            // Interval encoding: mask1 denotes every integer0..amount, without
            // truncation to a bitset or the policy offer arena's capacity.
            command[RESOLUTION_CHOICE_CMD_VALUE] =
                max(0, header[H_LIFE0 + header[H_CHOICE_PLAYER]]);
            error = preflight_resolution_scalar_answer(actions, command);
            domain[SCALAR_DOMAIN_AMOUNT] = command[RESOLUTION_CHOICE_CMD_VALUE];
            domain[SCALAR_DOMAIN_MASK] = error ? 0 : 1;
        } else {
            command[RESOLUTION_CHOICE_CMD_VALUE] = LIBRARY_PLACEMENT_BOTTOM;
            error = preflight_resolution_scalar_answer(actions, command);
            domain[SCALAR_DOMAIN_MASK] = error ? 0 : 3;
        }
        domain[SCALAR_DOMAIN_ERROR] = error;
        return;
    }
    int mask = 0, rejected = ERR_COMMAND;
    if (kind == CHOICE_KIND_KEYWORD) {
        const int *frame = stack + (header[H_STACK_COUNT] - 1) * FRAME_WORDS;
        // Certify the same still-suspended native instruction which produced
        // this envelope. The ordinary command consumer itself remains unchanged.
        int pc = header[H_PC];
        if (pc < 0 || pc >= program_count ||
            programs[pc * PROGRAM_WORDS + P_OPCODE] != OP_CHOOSE_SOURCE_KEYWORD ||
            programs[pc * PROGRAM_WORDS + 1] != header[H_CHOICE_FILTER] ||
            frame[FR_CONTROLLER] != header[H_CHOICE_PLAYER] ||
            frame[FR_SOURCE] != header[H_CHOICE_SUBJECT] ||
            frame[FR_INCARNATION] != header[H_CHOICE_SUBJECT_INCARNATION]) {
            domain[SCALAR_DOMAIN_ERROR] = ERR_STALE;
            return;
        }
        int context = source_keyword_context(actions, header[H_CHOICE_FILTER],
            header[H_CHOICE_SUBJECT], header[H_CHOICE_SUBJECT_INCARNATION]);
        if (context <= 0) {
            domain[SCALAR_DOMAIN_ERROR] = context < 0 ? -context : ERR_STALE;
            return;
        }
        for (int bit = 0; bit < 31; ++bit) {
            int value = 1 << bit;
            command[RESOLUTION_CHOICE_CMD_VALUE] = value;
            int error = preflight_keyword_choice(actions, command);
            if (!error) {
                mask |= value;
            } else if (error != ERR_COMMAND) {
                rejected = error;
            }
        }
    } else {
        for (int color = 0; color < MANA_TYPE_COUNT; ++color) {
            command[RESOLUTION_CHOICE_CMD_VALUE] = color;
            ManaSourceActivation facts;
            int error = preflight_mana_color_answer(actions, command, facts);
            if (!error) {
                mask |= 1 << color;
                domain[SCALAR_DOMAIN_AMOUNT] = facts.amount;
                domain[SCALAR_DOMAIN_RESTRICTION] = facts.restriction;
                domain[SCALAR_DOMAIN_RED_BONUS] = facts.red_bonus;
            } else if (error != ERR_COMMAND) {
                rejected = error;
            }
        }
    }
    domain[SCALAR_DOMAIN_MASK] = mask;
    domain[SCALAR_DOMAIN_ERROR] = mask ? 0 : rejected;
}
