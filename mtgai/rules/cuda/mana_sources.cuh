// Resolve only live delayed grants, never scan the card catalogue. Tap eligibility
// and the actual positive base amount are established by the activation service.
// Current Mountain membership is captured before costs can sacrifice the source.
__device__ bool mana_source_red_bonus(
    const ActionState &state, int slot, int player, int amount, int &bonus) {
    bonus = 0;
    if (amount <= 0) {
        return true;
    }
    for (int index = 0; index < EFFECTS; ++index) {
        const int *grant = state.effects + index * EFFECT_WORDS;
        bonus += grant[FX_ACTIVE] && grant[FX_KIND] == FX_KIND_MOUNTAIN_TAP_RED_MANA &&
                 grant[FX_TARGET] == -(player + 2) && grant[FX_TURN] == state.header[H_TURN];
    }
    if (!bonus) {
        return true;
    }
    const int *object = state.objects + slot * OBJECT_WORDS;
    const int *stat = state.stats + slot * STAT_WORDS;
    if (stat[STAT_INCARNATION] != object[F_INCARNATION] || stat[STAT_MOUNTAIN] < 0) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    if (!stat[STAT_MOUNTAIN]) {
        bonus = 0;
    }
    return true;
}

// The bonus is unrestricted (CR106.6); a restriction on base production does
// not become a restriction on mana produced by an independent triggered ability.
__device__ bool validate_mana_source_pool(
    const ActionState &state, int player, int color, int amount, int red_bonus) {
    int base = state.mana[player * MANA_TYPE_COUNT + color];
    int red = state.mana[player * MANA_TYPE_COUNT + 3];
    if (base < 0 || (red_bonus && red < 0)) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    if (base > 2147483647 - amount ||
        (red_bonus && (red > 2147483647 - red_bonus ||
                          (color == 3 && base + amount > 2147483647 - red_bonus)))) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    return true;
}

// CR605.4: each delayed mana ability resolves immediately after base production,
// before payment continues. This creates no tap and cannot recursively trigger.
__device__ void commit_mana_source_red_bonus(const ActionState &state, int player, int bonus) {
    if (!bonus) {
        return;
    }
    for (int index = 0; index < EFFECTS; ++index) {
        const int *grant = state.effects + index * EFFECT_WORDS;
        if (!grant[FX_ACTIVE] || grant[FX_KIND] != FX_KIND_MOUNTAIN_TAP_RED_MANA ||
            grant[FX_TARGET] != -(player + 2) || grant[FX_TURN] != state.header[H_TURN]) {
            continue;
        }
        turn_event(state.header, state.events, EV_MANA_ADDED, grant[FX_POWER],
            grant[FX_INCARNATION], player, 0);
        int *event = state.events + (state.header[H_EVENT_COUNT] - 1) * EVENT_WORDS;
        event[E_COLOR] = 3;
        event[E_AMOUNT] = 1;
        event[E_ABILITY] = grant[FX_KEYWORDS];
        ++state.mana[player * MANA_TYPE_COUNT + 3];
        int source = grant[FX_POWER];
        const int *producer =
            source > 0 && source < state.slots ? state.objects + source * OBJECT_WORDS : nullptr;
        bool same = producer && producer[F_INCARNATION] == grant[FX_INCARNATION];
        observe_mana(state.mana_observer, state.header, MO_KIND_ADD, player, grant[FX_POWER],
            grant[FX_INCARNATION], same ? producer[F_DEFINITION] : -1, grant[FX_KEYWORDS], 3,
            MR_NONE, 1, MO_REASON_BONUS, 0,
            same ? mana_observation_physical_kind(producer) : MPK_UNKNOWN,
            same ? producer[F_PRINTED_DEFINITION] : -1);
        trace(state.header, state.logs, T_MANA, grant[FX_POWER], grant[FX_INCARNATION], 0, 1,
            state.mana[player * MANA_TYPE_COUNT + 3], state.header[H_BOUNDARY_GROUP],
            state.tracing);
    }
}

__device__ bool mana_source_color(
    const ActionState &state, int slot, const int *rule, int choice, int &color) {
    int choices = rule[ACTIVATION_COLOR_CHOICES];
    if (choices && (choice < 0 || choice >= MANA_TYPE_COUNT || !(choices & (1 << choice)))) {
        fail(state.header, ERR_COMMAND);
        return false;
    }
    color = choices ? choice : rule[ACTIVATION_COLOR];
    if (rule[ACTIVATION_CHOSEN_ENTRY_COLOR]) {
        const int *memory = state.turn_objects + slot * TURN_OBJECT_WORDS;
        if (memory[TO_CHOSEN_COLOR_LIFETIME] !=
                state.objects[slot * OBJECT_WORDS + F_INCARNATION] ||
            memory[TO_CHOSEN_COLOR] == -1) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
        if (memory[TO_CHOSEN_COLOR] == -2) {
            fail(state.header, ERR_COMMAND);
            return false;
        }
        color = memory[TO_CHOSEN_COLOR];
    }
    if (color < 0 || color >= MANA_TYPE_COUNT ||
        (rule[ACTIVATION_CHOSEN_ENTRY_COLOR] && color >= 5)) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    return true;
}

// Current characteristic cardinality is derived before costs; no source/card ID
// participates. Unknown controlled creature powers cannot certify a quantity.
__device__ bool mana_source_amount(
    const ActionState &state, const int *rule, int player, int &amount) {
    amount = rule[ACTIVATION_AMOUNT];
    if (!rule[ACTIVATION_DISTINCT_POWER_AMOUNT]) {
        return true;
    }
    amount = 0;
    for (int slot = 1; slot < state.slots; ++slot) {
        const int *obj = state.objects + slot * OBJECT_WORDS;
        if (obj[F_ZONE] != Z_BATTLEFIELD) {
            continue;
        }
        if (obj[F_CREATURE] == 0) {
            continue;
        }
        if (obj[F_CONTROLLER] < 0 || (obj[F_CONTROLLER] == player && obj[F_CREATURE] < 0)) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
        if (obj[F_CONTROLLER] != player || !obj[F_CREATURE]) {
            continue;
        }
        const int *stats = state.stats + slot * STAT_WORDS;
        if (!current_pt_known(stats) || stats[STAT_INCARNATION] != obj[F_INCARNATION]) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
        bool seen = false;
        for (int previous = 1; previous < slot; ++previous) {
            const int *other = state.objects + previous * OBJECT_WORDS;
            seen |= other[F_ZONE] == Z_BATTLEFIELD && other[F_CONTROLLER] == player &&
                    other[F_CREATURE] == 1 &&
                    state.stats[previous * STAT_WORDS + STAT_POWER] == stats[STAT_POWER];
        }
        amount += !seen;
    }
    return true;
}

// Rule-owned tap-mana profiles. This view is ephemeral, not per-game storage.
__device__ bool prepare_mana_source(const ActionState &state, int slot, int incarnation,
    int ability, int player, int choice, ManaSourceActivation &output, bool defer_color) {
    // Bounded staged driver supports a positive locked mana total only.
    // Whether a {0} payment grants this window remains unresolved; this is
    // an implementation limit, never a rules-illegality verdict.
    if (state.header[H_MODE] == M_ANNOUNCEMENT) {
        if (state.header[H_ANNOUNCEMENT_GENERIC] < 0) {
            fail(state.header, ERR_COMMAND);
            return false;
        }
        bool positive =
            state.header[H_ANNOUNCEMENT_GENERIC] || state.header[H_ANNOUNCEMENT_HYBRID_COUNT];
        for (int color = 0; color < MANA_TYPE_COUNT; ++color) {
            positive |= state.header[H_ANNOUNCEMENT_WHITE + color] != 0;
        }
        if (!positive) {
            fail(state.header, ERR_UNSUPPORTED);
            return false;
        }
    }
    if (!live_source(state.objects, slot, incarnation, state.slots) ||
        state.objects[slot * OBJECT_WORDS + F_CONTROLLER] != player) {
        fail(state.header, ERR_STALE);
        return false;
    }
    const int *obj = state.objects + slot * OBJECT_WORDS;
    const int *rule = resolve_activated_ability(state, slot, ability, player);
    if (!rule || !rule[ACTIVATION_MANA] || !rule[ACTIVATION_IMPLEMENTED] ||
        rule[ACTIVATION_ZONE] != Z_BATTLEFIELD) {
        fail(state.header, ERR_UNSUPPORTED);
        return false;
    }
    if (!validate_source_tap_eligibility(state, slot, incarnation, player)) {
        return false;
    }
    int choices = rule[ACTIVATION_COLOR_CHOICES];
    output.color = -1;
    if (defer_color &&
        (!choices || rule[ACTIVATION_SACRIFICE] || rule[ACTIVATION_CHOSEN_ENTRY_COLOR])) {
        fail(state.header, ERR_UNSUPPORTED);
        return false;
    }
    if (!defer_color && !mana_source_color(state, slot, rule, choice, output.color)) {
        return false;
    }
    if (!mana_source_amount(state, rule, player, output.amount)) {
        return false;
    }
    output.restriction = rule[ACTIVATION_MANA_RESTRICTION];
    if ((!defer_color && (output.color < 0 || output.color >= MANA_TYPE_COUNT)) ||
        output.amount < 0 || (!output.amount && !rule[ACTIVATION_DISTINCT_POWER_AMOUNT]) ||
        (choices & ~31) || rule[ACTIVATION_SACRIFICE] < 0 || rule[ACTIVATION_SACRIFICE] > 1 ||
        (output.restriction != MR_NONE && output.restriction != MR_NOT_HAND_SPELL &&
            output.restriction != MR_PLANESWALKER_SPELL)) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    bool sacrifice = rule[ACTIVATION_SACRIFICE];
    if (sacrifice && (obj[F_OWNER] < 0 || obj[F_OWNER] >= PLAYER_COUNT || obj[F_TOKEN] < 0)) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    // Reserve movement and possible token cessation lifetimes before costs.
    if (sacrifice && incarnation >= 2147483646) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    if (sacrifice && !validate_zone_movement(state.header, obj, Z_GRAVEYARD, state.source_info)) {
        return false;
    }
    if (!mana_source_red_bonus(state, slot, player, output.amount, output.red_bonus)) {
        return false;
    }
    output.events = (sacrifice ? 3 : 1) + (output.amount > 0) + output.red_bonus;
    output.departure_facts = sacrifice ? required_departure_facts(*state.source_info, slot) : 0;
    return true;
}

__device__ void commit_mana_source(const ActionState &state, int slot, const int *rule, int color,
    int player, int amount, int red_bonus) {
    int *obj = state.objects + slot * OBJECT_WORDS;
    int incarnation = obj[F_INCARNATION], creature = obj[F_CREATURE];
    int definition = obj[F_DEFINITION];
    int physical_kind = mana_observation_physical_kind(obj);
    int printed_definition = obj[F_PRINTED_DEFINITION];
    commit_source_tap(state, slot, player);
    if (rule[ACTIVATION_SACRIFICE]) {
        turn_event(state.header, state.events, EV_SACRIFICED, slot, incarnation, player, creature);
        int *cost = state.events + (state.header[H_EVENT_COUNT] - 1) * EVENT_WORDS;
        cost[E_FROM_ZONE] = Z_BATTLEFIELD;
        cost[E_TO_ZONE] =
            zone_movement_destination(state.header, obj, Z_GRAVEYARD, state.source_info);
        cost[E_ABILITY] = rule[ACTIVATION_ABILITY];
        trace(state.header, state.logs, T_SACRIFICE, slot, incarnation, 0, rule[ACTIVATION_ABILITY],
            0, state.header[H_BOUNDARY_GROUP], state.tracing);
        move_object(state.header, state.objects, state.events, slot, Z_GRAVEYARD,
            state.header[H_BOUNDARY_GROUP], state.logs, state.tracing, state.source_info);
        int *movement = state.events + (state.header[H_EVENT_COUNT] - 1) * EVENT_WORDS;
        movement[E_TURN_STEP] = state.header[H_TURN_STEP];
        movement[E_TURN] = state.header[H_TURN];
    }
    // The producing source may now be gone. Its captured controller/lifetime
    // still identify this immediate mana ability (CR 605.3, 608.2h).
    if (amount > 0) {
        turn_event(state.header, state.events, EV_MANA_ADDED, slot, incarnation, player, creature);
        int *event = state.events + (state.header[H_EVENT_COUNT] - 1) * EVENT_WORDS;
        event[E_COLOR] = color;
        event[E_AMOUNT] = amount;
        event[E_ABILITY] = rule[ACTIVATION_ABILITY];
        state.mana[player * MANA_TYPE_COUNT + color] += amount;
        add_restricted_mana(state.header, state.restricted_mana, player, color,
            rule[ACTIVATION_MANA_RESTRICTION], amount);
        observe_mana(state.mana_observer, state.header, MO_KIND_ADD, player, slot, incarnation,
            definition, rule[ACTIVATION_ABILITY], color, rule[ACTIVATION_MANA_RESTRICTION], amount,
            MO_REASON_BASE, 0, physical_kind, printed_definition);
    }
    commit_mana_source_red_bonus(state, player, red_bonus);
    trace(state.header, state.logs, T_ACTIVATE, slot, incarnation, 0, color,
        state.mana[player * MANA_TYPE_COUNT + color], state.header[H_BOUNDARY_GROUP],
        state.tracing);
}

// A required effect color can remain unanswered after the tap cost. The ability
// is immediate and never owns an ordinary spell-stack frame (CR 605.3).
__device__ void begin_pending_mana(
    const ActionState &state, const int *request, int player, int transaction) {
    int *header = state.header;
    if (header[H_MODE] != M_ANNOUNCEMENT || !transaction ||
        transaction != header[H_ANNOUNCEMENT_FRAME] || !header[H_STACK_COUNT] ||
        header[H_CHOICE_KIND] || header[H_CHOICE_REQUEST] == 2147483647 ||
        request[ANN_KIND] != ANN_KIND_ACTIVATE || request[ANN_MANA_CHOICE] != -1) {
        fail(header, ERR_COMMAND);
        return;
    }
    const int *frame = state.stack + (header[H_STACK_COUNT] - 1) * FRAME_WORDS;
    if (frame[FR_INSTANCE] != transaction || frame[FR_CONTROLLER] != player) {
        fail(header, ERR_COMMAND);
        return;
    }
    for (int word = ANN_PLAN_START; word < ANNOUNCEMENT_WORDS; ++word) {
        if (word != ANN_MANA_CHOICE && request[word]) {
            fail(header, ERR_COMMAND);
            return;
        }
    }
    int slot = request[ANN_SLOT], incarnation = request[ANN_INCARNATION];
    ManaSourceActivation output;
    if (!action_permitted(state.source_info->effects, header, state.objects, state.stats,
            state.stack, state.subscriptions, player, ACTION_ACTIVATE_MANA, state.slots) ||
        !prepare_mana_source(
            state, slot, incarnation, request[ANN_ABILITY], player, -1, output, true)) {
        if (header[H_MODE] != M_ERROR) {
            fail(header, ERR_COMMAND);
        }
        return;
    }
    if (output.events > EVENTS - header[H_EVENT_COUNT]) {
        fail(header, ERR_CAPACITY);
        return;
    }
    // The effect choice follows the tap cost. Reserve the independent bonus
    // now; validate the selected base color when its answer actually arrives.
    if (output.red_bonus && !validate_mana_source_pool(state, player, 3, 0, output.red_bonus)) {
        return;
    }
    commit_source_tap(state, slot, player);
    header[H_MANA_ABILITY] = request[ANN_ABILITY];
    begin_resolution_choice(state, CHOICE_KIND_MANA_COLOR, player, transaction, slot, incarnation);
}

// Pure pending-answer preflight. Existing helpers report only to the private
// diagnostic header; all borrowed world views remain read-only until commit.
__device__ int preflight_mana_color_answer(
    const ActionState &world, const int *command, ManaSourceActivation &output) {
    int scratch[HEADER_WORDS];
    for (int word = 0; word < HEADER_WORDS; ++word) {
        scratch[word] = world.header[word];
    }
    SourceInfoState info = *world.source_info;
    info.header = scratch;
    ActionState state = world;
    state.header = scratch;
    state.source_info = &info;
    int *header = state.header;
    int slot = header[H_CHOICE_SUBJECT], incarnation = header[H_CHOICE_SUBJECT_INCARNATION];
    int player = header[H_CHOICE_PLAYER], color = command[RESOLUTION_CHOICE_CMD_VALUE];
    if (header[H_MODE] != M_OBJECT_CHOICE || header[H_CHOICE_KIND] != CHOICE_KIND_MANA_COLOR ||
        command[C_KIND] != CMD_CHOOSE_RESOLUTION ||
        command[RESOLUTION_CHOICE_CMD_PLAYER] != player ||
        command[RESOLUTION_CHOICE_CMD_REQUEST] != header[H_CHOICE_REQUEST] ||
        !header[H_ANNOUNCEMENT_FRAME] || header[H_CHOICE_FRAME] != header[H_ANNOUNCEMENT_FRAME] ||
        !header[H_STACK_COUNT]) {
        return ERR_COMMAND;
    }
    const int *frame = state.stack + (header[H_STACK_COUNT] - 1) * FRAME_WORDS;
    if (frame[FR_INSTANCE] != header[H_ANNOUNCEMENT_FRAME] || frame[FR_CONTROLLER] != player ||
        !live_source(state.objects, slot, incarnation, state.slots) ||
        state.objects[slot * OBJECT_WORDS + F_CONTROLLER] != player) {
        return ERR_STALE;
    }
    const int *rule = resolve_activated_ability(state, slot, header[H_MANA_ABILITY], player);
    int amount = 0, actual_color = -1, red_bonus = 0;
    if (!rule || !rule[ACTIVATION_MANA] || !rule[ACTIVATION_COLOR_CHOICES] ||
        !mana_source_color(state, slot, rule, color, actual_color) ||
        !mana_source_amount(state, rule, player, amount) ||
        !mana_source_red_bonus(state, slot, player, amount, red_bonus)) {
        return header[H_MODE] == M_ERROR ? header[H_ERROR] : ERR_PROGRAM;
    }
    int restricted[RESTRICTED_MANA_WORDS];
    for (int word = 0; word < RESTRICTED_MANA_WORDS; ++word) {
        restricted[word] = state.restricted_mana[word];
    }
    if (amount < 0 || !validate_mana_source_pool(state, player, actual_color, amount, red_bonus) ||
        (amount > 0) + red_bonus > EVENTS - header[H_EVENT_COUNT] ||
        (amount && !add_restricted_mana(header, restricted, player, actual_color,
                       rule[ACTIVATION_MANA_RESTRICTION], amount))) {
        return header[H_MODE] == M_ERROR ? header[H_ERROR] : ERR_CAPACITY;
    }
    output.color = actual_color;
    output.amount = amount;
    output.restriction = rule[ACTIVATION_MANA_RESTRICTION];
    output.red_bonus = red_bonus;
    output.events = (amount > 0) + red_bonus;
    output.departure_facts = 0;
    return 0;
}

__device__ void apply_mana_color_answer(const ActionState &state, const int *command) {
    ManaSourceActivation output;
    int error = preflight_mana_color_answer(state, command, output);
    if (error) {
        fail(state.header, error);
        return;
    }
    int *header = state.header;
    int slot = header[H_CHOICE_SUBJECT], incarnation = header[H_CHOICE_SUBJECT_INCARNATION];
    int player = header[H_CHOICE_PLAYER];
    int actual_color = output.color, amount = output.amount, red_bonus = output.red_bonus;
    if (amount > 0) {
        turn_event(header, state.events, EV_MANA_ADDED, slot, incarnation, player,
            state.objects[slot * OBJECT_WORDS + F_CREATURE]);
        int *event = state.events + (header[H_EVENT_COUNT] - 1) * EVENT_WORDS;
        event[E_COLOR] = actual_color;
        event[E_AMOUNT] = amount;
        event[E_ABILITY] = header[H_MANA_ABILITY];
        state.mana[player * MANA_TYPE_COUNT + actual_color] += amount;
        add_restricted_mana(
            header, state.restricted_mana, player, actual_color, output.restriction, amount);
        observe_mana(state.mana_observer, header, MO_KIND_ADD, player, slot, incarnation,
            state.objects[slot * OBJECT_WORDS + F_DEFINITION], header[H_MANA_ABILITY], actual_color,
            output.restriction, amount, MO_REASON_BASE, 0,
            mana_observation_physical_kind(state.objects + slot * OBJECT_WORDS),
            state.objects[slot * OBJECT_WORDS + F_PRINTED_DEFINITION]);
    }
    commit_mana_source_red_bonus(state, player, red_bonus);
    finish_resolution_choice(header);
    header[H_MANA_ABILITY] = 0;
    ++header[H_COMMAND];
    // The chosen mana effect is complete (CR605.3b). The shared event scanner
    // returns to the still-locked announcement after retaining normal triggers.
    header[H_EVENT] = header[H_SCAN] = 0;
    header[H_MODE] = M_MATCH;
}
