// CR604/611: persistent rules query live subscriptions, not a copied header value.
// Returns one matching rule's value, zero if absent, and -1 on missing facts.
__device__ int controller_player_rule(const int *effects, int *header, const int *objects,
    const int *subscriptions, int slots, int player, int kind, int fallback) {
    if (player < 0 || player >= PLAYER_COUNT) {
        fail(header, ERR_UNKNOWN);
        return -1;
    }
    int value = fallback, timestamp = -1;
    for (int index = 0; index < header[H_SUBSCRIPTION_COUNT]; ++index) {
        const int *rule = subscriptions + index * SUB_WORDS;
        if (rule[SUB_STATIC_RULE] != kind || rule[SUB_ENABLED] == 0 ||
            !live_source(objects, rule[SUB_SOURCE], rule[SUB_INCARNATION], slots)) {
            continue;
        }
        const int *source = objects + rule[SUB_SOURCE] * OBJECT_WORDS;
        if ((source[F_DEFINITION] >= 0 && source[F_DEFINITION] != rule[SUB_DEFINITION]) ||
            (source[F_CONTROLLER] >= 0 && source[F_CONTROLLER] != player) ||
            ability_loss_timestamp(effects, objects, subscriptions, header[H_SUBSCRIPTION_COUNT],
                rule[SUB_SOURCE], slots)) {
            continue;
        }
        if (source[F_DEFINITION] < 0 || source[F_CONTROLLER] < 0 || rule[SUB_ENABLED] < 0 ||
            rule[SUB_TIMESTAMP] < 0) {
            fail(header, ERR_UNKNOWN);
            return -1;
        }
        if (rule[SUB_TIMESTAMP] >= timestamp) {
            timestamp = rule[SUB_TIMESTAMP];
            value = kind == STATIC_CONTROLLER_MAX_HAND_SIZE ? rule[SUB_STATIC_VALUE] : 1;
        }
    }
    return value;
}

__device__ int player_draw_step_skipped(const int *effects, int *header, const int *objects,
    const int *subscriptions, int slots, int player) {
    return controller_player_rule(effects, header, objects, subscriptions, slots, player,
        STATIC_CONTROLLER_SKIP_DRAW_STEP, 0);
}

__device__ int player_maximum_hand_size(const int *effects, int *header, const int *objects,
    const int *subscriptions, int slots, int player) {
    if (player < 0 || player >= PLAYER_COUNT) {
        fail(header, ERR_UNKNOWN);
        return -1;
    }
    return controller_player_rule(effects, header, objects, subscriptions, slots, player,
        STATIC_CONTROLLER_MAX_HAND_SIZE, header[H_HAND_LIMIT0 + player]);
}

// CR614: the graveyard belongs to the object's owner. The old controller and
// origin are immaterial. Cards and tokens qualify; an ephemeral spell copy does not.
__device__ int player_graveyard_exiled(const SourceInfoState &world, const int *object) {
    if (object[F_TOKEN] == 0 &&
        (object[F_SPELL_COPY] == COPY_KIND_SPELL || object[F_SPELL_COPY] == COPY_KIND_CARD)) {
        return 0;
    }
    int owner = object[F_OWNER];
    if (owner < 0 || owner >= PLAYER_COUNT) {
        // With no replacement source, unknown unrelated ownership is not needed.
        bool possible = false;
        for (int index = 0; index < world.header[H_SUBSCRIPTION_COUNT]; ++index) {
            const int *rule = world.subscriptions + index * SUB_WORDS;
            possible |=
                rule[SUB_STATIC_RULE] == STATIC_CONTROLLER_GRAVEYARD_EXILE && rule[SUB_ENABLED] &&
                live_source(world.objects, rule[SUB_SOURCE], rule[SUB_INCARNATION], world.slots);
        }
        if (!possible) {
            return 0;
        }
        fail(world.header, ERR_UNKNOWN);
        return -1;
    }
    int applies = controller_player_rule(world.effects, world.header, world.objects,
        world.subscriptions, world.slots, owner, STATIC_CONTROLLER_GRAVEYARD_EXILE, 0);
    if (applies <= 0) {
        return applies;
    }
    if (object[F_SPELL_COPY] != 0 && object[F_TOKEN] != 1) {
        fail(world.header, ERR_UNKNOWN);
        return -1;
    }
    return 1;
}

// CR119.4/119.4b: a zero payment is legal; positive payment needs enough life.
// The choice is a scalar interval, not a host-supplied effect result.
__device__ bool effect_pay_controller_life(const EffectState &state) {
    int *header = state.header;
    int *frame = effect_frame(state);
    int player = frame[FR_CONTROLLER];
    if (player < 0 || player >= PLAYER_COUNT || !(header[H_LIFE_KNOWN] & (1 << player))) {
        fail(header, ERR_UNKNOWN);
        return false;
    }
    if (!header[H_CHOICE_KIND]) {
        if (begin_resolution_choice(*state.actions, CHOICE_KIND_OPTIONAL_LIFE_PAYMENT, player,
                frame[FR_INSTANCE], 0, 0)) {
            // Tagged scalar bounds reuse the choice envelope's two criterion words.
            header[H_CHOICE_FILTER] = 0;
            header[H_CHOICE_DEFINITION] = max(0, header[H_LIFE0 + player]);
        }
        return false;
    }
    int amount = header[H_CHOICE_ANSWER];
    if (header[H_CHOICE_KIND] != CHOICE_KIND_OPTIONAL_LIFE_PAYMENT ||
        header[H_CHOICE_PLAYER] != player || header[H_CHOICE_FRAME] != frame[FR_INSTANCE] ||
        amount < 0 || (amount && amount > header[H_LIFE0 + player])) {
        fail(header, ERR_STALE);
        return false;
    }
    if (!apply_life_change(header, player, -(long long)amount)) {
        return false;
    }
    header[H_VALUE] = amount;
    finish_resolution_choice(header);
    return true;
}

// One card per continuation: payment is not repeated when disclosure/event work
// suspends resolution. No priority/SBA occurs between draws of this instruction.
__device__ bool effect_draw_controller_value(const EffectState &state) {
    if (state.header[H_VALUE] < 0) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    if (!state.header[H_VALUE]) {
        return true;
    }
    if (!draw_card_for(*state.actions, effect_frame(state)[FR_CONTROLLER], CONT_RESOLVE_EFFECT)) {
        if (state.header[H_MODE] != M_ERROR) {
            state.header[H_MODE] = M_EFFECT_DRAW;
        }
        return false;
    }
    --state.header[H_VALUE];
    return state.header[H_VALUE] == 0;
}

// Current resolution membership, using the independent frame's controller.
// Known exclusions precede unrelated unknown traits. All mutations are atomic
// with respect to missing knowledge/capacity; stun replaces an actual untap.
__device__ bool effect_untap_controller_tokens(const EffectState &state) {
    const int *frame = state.stack + (state.header[H_STACK_COUNT] - 1) * FRAME_WORDS;
    int controller = frame[FR_CONTROLLER];
    if (controller < 0 || controller >= PLAYER_COUNT) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    int count = 0, transitions = 0;
    for (int slot = 1; slot < state.slots; ++slot) {
        const int *object = state.objects + slot * OBJECT_WORDS;
        if ((object[F_ZONE] >= 0 && object[F_ZONE] != Z_BATTLEFIELD) || object[F_TOKEN] == 0 ||
            object[F_TAPPED] == 0 ||
            (object[F_CONTROLLER] >= 0 && object[F_CONTROLLER] != controller)) {
            continue;
        }
        if (object[F_ZONE] != Z_BATTLEFIELD || object[F_TOKEN] != 1 ||
            object[F_CONTROLLER] != controller || object[F_TAPPED] < 0 || object[F_TAPPED] > 1) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
        if (!object[F_TAPPED]) {
            continue;
        }
        if (object[F_STUN_COUNTERS] < 0 || (!object[F_STUN_COUNTERS] && object[F_CREATURE] < 0) ||
            object[F_INCARNATION] <= 0) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
        count += object[F_STUN_COUNTERS] == 0;
        ++transitions;
    }
    if (count > EVENTS || (state.tracing && transitions > TRACES - state.header[H_TRACE_COUNT])) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    begin_turn_events(state.header, CONT_RESOLVE_EFFECT);
    for (int slot = 1; slot < state.slots; ++slot) {
        int *object = state.objects + slot * OBJECT_WORDS;
        if (object[F_ZONE] != Z_BATTLEFIELD || object[F_TOKEN] != 1 ||
            object[F_CONTROLLER] != controller || object[F_TAPPED] != 1) {
            continue;
        }
        if (object[F_STUN_COUNTERS]) {
            --object[F_STUN_COUNTERS];
            trace(state.header, state.logs, T_COUNTER, slot, object[F_INCARNATION],
                frame[FR_INSTANCE], -1, object[F_STUN_COUNTERS], frame[FR_EVENT_GROUP],
                state.tracing);
        } else {
            commit_untap(state.header, state.objects, state.events, slot, state.logs, state.tracing,
                frame[FR_INSTANCE]);
        }
    }
    state.header[H_MODE] = M_MATCH;
    return true;
}

// CR614: current battlefield control and current creature type, not ownership.
// The whole movement group supplies its old world before any member departs.
__device__ int opponent_creature_death_exiled(const SourceInfoState &world, const int *object) {
    bool possible = false;
    for (int index = 0; index < world.header[H_SUBSCRIPTION_COUNT]; ++index) {
        const int *rule = world.subscriptions + index * SUB_WORDS;
        possible |=
            rule[SUB_STATIC_RULE] == STATIC_OPPONENT_CREATURE_DIES_EXILE && rule[SUB_ENABLED] &&
            live_source(world.objects, rule[SUB_SOURCE], rule[SUB_INCARNATION], world.slots);
    }
    if (!possible) {
        return 0;
    }
    int controller = object[F_CONTROLLER];
    if (controller < 0 || controller >= PLAYER_COUNT) {
        fail(world.header, ERR_UNKNOWN);
        return -1;
    }
    int applies = controller_player_rule(world.effects, world.header, world.objects,
        world.subscriptions, world.slots, 1 - controller, STATIC_OPPONENT_CREATURE_DIES_EXILE, 0);
    if (applies <= 0) {
        return applies;
    }
    int slot = int((object - world.objects) / OBJECT_WORDS);
    const int *stats = world.stats + slot * STAT_WORDS;
    int types = stats[STAT_TYPES];
    if (stats[STAT_INCARNATION] != object[F_INCARNATION] || types < 0) {
        fail(world.header, ERR_UNKNOWN);
        return -1;
    }
    return (types & TYPE_CREATURE) != 0;
}
