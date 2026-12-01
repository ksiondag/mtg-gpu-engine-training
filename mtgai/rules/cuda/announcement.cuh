// Private import: implementation remains with the existing main-owned costs.
__device__ bool select_two_brid_cost(
    int *header, int descriptor, int selected, ManaCostView &cost, int *colored);

__device__ bool prepare_entry_behold(
    const ActionState &state, int slot, const int *definition, int player);
__device__ void commit_entry_behold(
    const ActionState &state, int slot, const int *definition, int player, int instance);
// Private consumers of entry's shared witness/disclosure service.
__device__ bool validate_behold_witness(const ActionState &state, int subtype, int slot,
    int incarnation, int definition, int player, int &events);
__device__ void commit_behold_witness(
    const ActionState &state, int slot, int definition, int player, int instance);
// These public-characteristic services remain in their existing translation units.
// Convoke is a payment method, not a target, mana ability or mana production.
__device__ int current_public_colors(
    const int *object, const PublicCardTypesView &definitions, const int *stats);

// Borrow the existing four-word payment storage through a distinct typed slice.
// PAY_ABILITY is zero; choice -1 pays generic, 0..4 pays a current colored pip.
// Only this temporary payable view changes; the CR601.2f locked total is retained.
__device__ bool preflight_convoke(const ActionState &state, const int *card, const int *request,
    int player, const int *payments, int capacity, const ManaCostView &locked,
    ManaCostView &payable, int *colored, int &events) {
    int start = request[ANN_CONVOKE_START], count = request[ANN_CONVOKE_COUNT];
    payable = locked;
    events = 0;
    if (start < 0 || start > capacity || count < 0 || count > capacity - start || count > EVENTS) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    if ((!count && start) || (count && !(card[CARD_KEYWORDS] & KW_CONVOKE))) {
        fail(state.header, ERR_COMMAND);
        return false;
    }
    for (int color = 0; color < MANA_TYPE_COUNT; ++color) {
        colored[color] = locked.colored[color];
    }
    payable.colored = colored;
    const PublicCardTypesView definitions = {state.definitions, state.definition_count,
        state.colors, state.search_definitions, state.search_definition_count};
    int sacrifice = request[ANN_KIND] == ANN_KIND_PAY_COST
                        ? state.header[H_ANNOUNCEMENT_SACRIFICE_SLOT]
                        : request[ANN_SACRIFICE_SLOT];
    int mana_start = request[ANN_PLAN_START], mana_count = request[ANN_PLAN_COUNT];
    if (mana_start < 0 || mana_start > capacity || mana_count < 0 ||
        mana_count > capacity - mana_start) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    for (int index = 0; index < count; ++index) {
        const int *row = payments + (start + index) * PAYMENT_SOURCE_WORDS;
        int slot = row[PAY_SLOT], incarnation = row[PAY_INCARNATION];
        int choice = row[PAY_MANA_CHOICE];
        if (!live_source(state.objects, slot, incarnation, state.slots)) {
            fail(state.header, ERR_STALE);
            return false;
        }
        const int *object = state.objects + slot * OBJECT_WORDS;
        const int *stats = state.stats + slot * STAT_WORDS;
        int types = stats[STAT_INCARNATION] == incarnation ? stats[STAT_TYPES] : -1;
        if ((types >= 0 && !(types & TYPE_CREATURE)) ||
            (object[F_CONTROLLER] >= 0 && object[F_CONTROLLER] != player) || object[F_TAPPED] > 0) {
            fail(state.header, ERR_COMMAND);
            return false;
        }
        if (object[F_CONTROLLER] < 0 || object[F_TAPPED] < 0 || types < 0) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
        if (object[F_CONTROLLER] != player || object[F_TAPPED] || !(types & TYPE_CREATURE) ||
            row[PAY_ABILITY] || choice < -1 || choice >= MANA_TYPE_COUNT - 1 || slot == sacrifice ||
            slot == request[ANN_DISCARD_SLOT]) {
            fail(state.header, ERR_COMMAND);
            return false;
        }
        for (int previous = 0; previous < index; ++previous) {
            if (payments[(start + previous) * PAYMENT_SOURCE_WORDS + PAY_SLOT] == slot) {
                fail(state.header, ERR_COMMAND);
                return false;
            }
        }
        for (int mana = 0; mana < mana_count; ++mana) {
            if (payments[(mana_start + mana) * PAYMENT_SOURCE_WORDS + PAY_SLOT] == slot) {
                fail(state.header, ERR_COMMAND);
                return false;
            }
        }
        if (choice == -1) {
            if (payable.generic <= 0) {
                fail(state.header, ERR_COMMAND);
                return false;
            }
            --payable.generic;
        } else {
            int colors = current_public_colors(object, definitions, stats);
            if (colors < 0) {
                fail(state.header, ERR_UNKNOWN);
                return false;
            }
            if (!(colors & (1 << choice))) {
                fail(state.header, ERR_COMMAND);
                return false;
            }
            if (colored[choice] > 0) {
                --colored[choice];
            } else if (payable.hybrid_count > 0 && (payable.hybrid_mask & (1 << choice))) {
                --payable.hybrid_count;
            } else {
                fail(state.header, ERR_COMMAND);
                return false;
            }
        }
        ++events;
    }
    return true;
}

__device__ void commit_convoke(
    const ActionState &state, const int *request, int player, const int *payments) {
    for (int index = 0; index < request[ANN_CONVOKE_COUNT]; ++index) {
        const int *row = payments + (request[ANN_CONVOKE_START] + index) * PAYMENT_SOURCE_WORDS;
        commit_source_tap(state, row[PAY_SLOT], player);
    }
}

// Private import of the existing live controller/static-ability service.
__device__ int controller_player_rule(const int *effects, int *header, const int *objects,
    const int *subscriptions, int slots, int player, int kind, int fallback);

// CR118.9/601.2b/e: select an optional alternative, before additional costs
// and payment. The caller supplies the original zone even for an on-stack proposal.
// No state is retained or rechecked at 601.2h: a cost may remove the permission.
__device__ bool resolution_copy_base(const ActionState &state, const int *request) {
    const int *header = state.header;
    int slot = request[ANN_SLOT], incarnation = request[ANN_INCARNATION];
    if (slot <= 0 || slot >= state.slots) {
        return false;
    }
    int parent_instance = header[H_RESOLUTION_CAST_FRAME];
    if (header[H_CHOICE_KIND] == CHOICE_KIND_RESOLUTION_COPY_CAST) {
        parent_instance = header[H_CHOICE_FRAME];
    }
    if (!parent_instance || header[H_STACK_COUNT] <= 0) {
        return false;
    }
    for (int index = header[H_STACK_COUNT] - 1; index >= 0; --index) {
        const int *frame = state.stack + index * FRAME_WORDS;
        if (frame[FR_INSTANCE] != parent_instance || header[H_CARD_COPY_FRAME] != parent_instance ||
            header[H_CARD_COPY_BUDGET] <= 0) {
            continue;
        }
        for (int copy = 0; copy < 8; ++copy) {
            if (header[H_CARD_COPY_0_SLOT + copy * 2] == slot &&
                (header[H_CARD_COPY_0_INCARNATION + copy * 2] == incarnation ||
                    (state.objects[slot * OBJECT_WORDS + F_ZONE] == Z_STACK &&
                        header[H_CARD_COPY_0_INCARNATION + copy * 2] == incarnation - 1))) {
                return true;
            }
        }
    }
    return false;
}

__device__ bool select_spell_base(const ActionState &state, const int *card, const int *request,
    int player, int origin, ManaCostView &cost, int *colored) {
    int selected = request[ANN_BASE_COST];
    bool copy = resolution_copy_base(state, request);
    if (copy && selected != 1) {
        fail(state.header, ERR_COMMAND);
        return false;
    }
    if (selected == 0) {
        return true;
    }
    if (selected != 1 || request[ANN_KIND] != ANN_KIND_CAST || (origin != Z_HAND && !copy) ||
        request[ANN_FLASHBACK_OPTION] || card[CARD_KIND] == CARD_KIND_LAND ||
        request[ANN_CHOSEN_X] || request[ANN_TWO_BRID_COLORED]) {
        fail(state.header, ERR_COMMAND);
        return false;
    }
    int permitted = copy ? 1
                         : controller_player_rule(state.effects, state.header, state.objects,
                               state.subscriptions, state.slots, player,
                               STATIC_HAND_FREE_BASE_CREATURE_COUNT, 0);
    if (permitted != 1) {
        if (state.header[H_MODE] != M_ERROR) {
            fail(state.header, permitted < 0 ? ERR_UNKNOWN : ERR_COMMAND);
        }
        return false;
    }
    int creatures = 0;
    bool unknown = false;
    for (int slot = 1; !copy && slot < state.slots; ++slot) {
        const int *object = state.objects + slot * OBJECT_WORDS;
        if ((object[F_ZONE] >= 0 && object[F_ZONE] != Z_BATTLEFIELD) ||
            (object[F_CONTROLLER] >= 0 && object[F_CONTROLLER] != player)) {
            continue;
        }
        const int *stats = state.stats + slot * STAT_WORDS;
        int types = stats[STAT_INCARNATION] == object[F_INCARNATION] ? stats[STAT_TYPES] : -1;
        if (types >= 0 && !(types & TYPE_CREATURE)) {
            continue;
        }
        if (object[F_ZONE] != Z_BATTLEFIELD || object[F_CONTROLLER] != player || types < 0) {
            unknown = true;
        } else {
            ++creatures;
        }
    }
    if (card[CARD_MANA_VALUE] < 0 || (!copy && creatures < card[CARD_MANA_VALUE])) {
        fail(state.header, unknown || card[CARD_MANA_VALUE] < 0 ? ERR_UNKNOWN : ERR_COMMAND);
        return false;
    }
    for (int color = 0; color < MANA_TYPE_COUNT; ++color) {
        colored[color] = 0;
    }
    cost = {0, colored, 0, 0};
    return true;
}

// Cast admission is independent of battlefield continuous viability. Reuse the
// current physical-card threshold service; no cached count or card identity rule.
__device__ inline bool graveyard_cast_permitted(
    const ActionState &state, const int *card, int player) {
    if (!card[CARD_GRAVEYARD_CAST_MINIMUM]) {
        return true;
    }
    const ContinuousRulesView rules = {state.source_info->effects, state.objects,
        state.subscriptions, state.header[H_SUBSCRIPTION_COUNT], state.slots, state.stats};
    int permitted =
        current_zone_card_threshold(rules, player, Z_GRAVEYARD, card[CARD_GRAVEYARD_CAST_MINIMUM]);
    if (permitted != 1) {
        fail(state.header, permitted < 0 ? ERR_UNKNOWN : ERR_COMMAND);
        return false;
    }
    return true;
}

// CR607.2a/604.2: the link itself does not grant an independent duration.
// Current source controller, ability availability and own graveyard are queried
// at announcement. An already cast spell does not lose legality later.
__device__ int linked_exile_cast_permitted(
    const ActionState &state, int slot, int incarnation, int player) {
    bool unknown = false;
    for (int index = 0; index < EFFECTS; ++index) {
        const int *link = state.effects + index * EFFECT_WORDS;
        if (!link[FX_ACTIVE] || link[FX_KIND] != FX_KIND_LINKED_EXILE_CARD ||
            link[FX_TARGET] != slot || link[FX_INCARNATION] != incarnation ||
            !source_in_zone(state.objects, slot, incarnation, state.slots, Z_EXILE) ||
            !live_source(state.objects, link[FX_POWER], link[FX_TOUGHNESS], state.slots)) {
            continue;
        }
        const int *source = state.objects + link[FX_POWER] * OBJECT_WORDS;
        if (source[F_CONTROLLER] >= 0 && source[F_CONTROLLER] != player) {
            continue;
        }
        int loss = ability_loss_timestamp(state.effects, state.objects, state.subscriptions,
            state.header[H_SUBSCRIPTION_COUNT], link[FX_POWER], state.slots);
        if (loss > 0) {
            continue;
        }
        for (int row = 0; row < state.header[H_SUBSCRIPTION_COUNT]; ++row) {
            const int *rule = state.subscriptions + row * SUB_WORDS;
            if (rule[SUB_SOURCE] != link[FX_POWER] || rule[SUB_INCARNATION] != link[FX_TOUGHNESS] ||
                rule[SUB_STATIC_RULE] != STATIC_LINKED_EXILE_CAST ||
                rule[SUB_ABILITY] != link[FX_KEYWORDS] || rule[SUB_ENABLED] == 0 ||
                (source[F_DEFINITION] >= 0 && source[F_DEFINITION] != rule[SUB_DEFINITION])) {
                continue;
            }
            if (loss < 0 || source[F_CONTROLLER] < 0 || source[F_DEFINITION] < 0 ||
                rule[SUB_ENABLED] < 0) {
                unknown = true;
                continue;
            }
            const ContinuousRulesView rules = {state.effects, state.objects, state.subscriptions,
                state.header[H_SUBSCRIPTION_COUNT], state.slots, state.stats};
            int threshold =
                current_zone_card_threshold(rules, player, Z_GRAVEYARD, rule[SUB_STATIC_VALUE]);
            if (threshold == 1) {
                return 1;
            }
            unknown |= threshold < 0;
        }
    }
    return unknown ? -1 : 0;
}

// One printed additional-cost descriptor for query/emission callers. Native
// announcement still validates origin authority and the selected alternative.
__device__ int spell_selected_discard_cost(const int *card, int origin, int option) {
    return origin == Z_GRAVEYARD &&
                   (option == FLASHBACK_OPTION_INTRINSIC ||
                       (option == FLASHBACK_OPTION_DEFAULT && card[CARD_FLASHBACK]))
               ? card[CARD_FLASHBACK_SELECTED_DISCARD]
               : 0;
}

// CR609.4b: only the payable view changes. Keep locked total, mana value,
// actual spend types and purpose restrictions intact. ANY TYPE includes {C}.
__device__ bool payable_any_type(
    const ActionState &state, bool enabled, ManaCostView &cost, int *colored) {
    if (!enabled) {
        return true;
    }
    int invoice[9] = {cost.generic};
    for (int color = 0; color < MANA_TYPE_COUNT; ++color) {
        invoice[1 + color] = cost.colored[color];
    }
    invoice[7] = cost.hybrid_mask;
    invoice[8] = cost.hybrid_count;
    if (!payable_invoice_view(enabled, invoice, invoice)) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    if (enabled) {
        for (int color = 0; color < MANA_TYPE_COUNT; ++color) {
            colored[color] = invoice[1 + color];
        }
        cost = {invoice[0], colored, invoice[7], invoice[8]};
    }
    return true;
}

// Read-only admission invoices describe the actual payable view, including
// any-type permission, while commit retains the unchanged locked native total.
__device__ bool capture_payable_invoice(
    const ActionState &state, bool any_type, const ManaCostView &locked, int *invoice) {
    int colored[MANA_TYPE_COUNT];
    ManaCostView payable = locked;
    if (!payable_any_type(state, any_type, payable, colored)) {
        return false;
    }
    invoice[0] = payable.generic;
    for (int color = 0; color < MANA_TYPE_COUNT; ++color) {
        invoice[1 + color] = payable.colored[color];
    }
    invoice[1 + MANA_TYPE_COUNT] = payable.hybrid_mask;
    invoice[2 + MANA_TYPE_COUNT] = payable.hybrid_count;
    return true;
}

// Only the announcement consumer needs this persistent permission query.
__device__ bool exile_play_permitted(
    const int *header, const int *objects, int slots, int slot, int incarnation, int player);

// Only the current resolving frame can confer this one exact paid cast.
__device__ bool resolution_cast_permitted(
    const ActionState &state, const int *request, int player) {
    const int *header = state.header;
    bool copy = header[H_CHOICE_KIND] == CHOICE_KIND_RESOLUTION_COPY_CAST;
    return pending_resolution_cast(state, player) && request[ANN_KIND] == ANN_KIND_CAST &&
           (copy ? resolution_copy_base(state, request)
                 : request[ANN_SLOT] == header[H_CHOICE_SUBJECT] &&
                       request[ANN_INCARNATION] == header[H_CHOICE_SUBJECT_INCARNATION]) &&
           source_in_zone(
               state.objects, request[ANN_SLOT], request[ANN_INCARNATION], state.slots, Z_EXILE);
}

// A cast spell waits below its resolving parent. Staged casting temporarily
// releases CHOICE for ordinary mana color selections; the parent identity alone
// remains in its typed continuation word. The accepted spell frame is immutable.
__device__ void finish_resolution_cast(const ActionState &state) {
    int *header = state.header;
    int parent_instance = header[H_RESOLUTION_CAST_FRAME];
    if (!parent_instance || header[H_STACK_COUNT] < 2) {
        return;
    }
    int *parent = state.stack + (header[H_STACK_COUNT] - 2) * FRAME_WORDS;
    int *spell = parent + FRAME_WORDS;
    if (parent[FR_INSTANCE] != parent_instance || !spell[FR_SPELL] ||
        parent[FR_CONTROLLER] != spell[FR_CONTROLLER] || header[H_CHOICE_KIND]) {
        fail(header, ERR_STALE);
        return;
    }
    bool copy_cast = header[H_CARD_COPY_FRAME] == parent_instance && header[H_CARD_COPY_BUDGET] > 0;
    if (copy_cast) {
        int slot = spell[FR_SOURCE];
        int mana_value = state.stats[slot * STAT_WORDS + STAT_MANA_VALUE];
        int member = -1;
        for (int index = 0; index < 8; ++index) {
            if (header[H_CARD_COPY_0_SLOT + index * 2] == slot &&
                header[H_CARD_COPY_0_INCARNATION + index * 2] == spell[FR_INCARNATION] - 1) {
                member = index;
            }
        }
        if (member < 0 || mana_value < 0 || mana_value >= header[H_CARD_COPY_BUDGET]) {
            fail(header, ERR_STALE);
            return;
        }
        header[H_CARD_COPY_BUDGET] -= mana_value;
        header[H_CARD_COPY_0_SLOT + member * 2] = 0;
    }
    header[H_CHOICE_KIND] =
        copy_cast ? CHOICE_KIND_RESOLUTION_COPY_CAST : CHOICE_KIND_RESOLUTION_CAST;
    header[H_CHOICE_PLAYER] = spell[FR_CONTROLLER];
    header[H_CHOICE_FRAME] = parent_instance;
    header[H_CHOICE_SUBJECT] = spell[FR_SOURCE];
    header[H_CHOICE_SUBJECT_INCARNATION] = spell[FR_INCARNATION] - 1;
    header[H_CHOICE_ANSWER] = 1;
    for (int word = 0; word < FRAME_WORDS; ++word) {
        int saved = parent[word];
        parent[word] = spell[word];
        spell[word] = saved;
    }
    header[H_RESOLUTION_CAST_FRAME] = 0;
    header[H_CONTINUATION] = CONT_RESOLVE_EFFECT;
}

// Behold (CR 701.4): controlled permanent selection or hand reveal, never targeting.
__device__ bool preflight_behold(const ActionState &state, const int *card, const int *request,
    int player, ManaCostView &cost, int &events) {
    int slot = request[ANN_BEHOLD_SLOT];
    if (!card[CARD_BEHOLD_SUBTYPE]) {
        if (slot || request[ANN_BEHOLD_INCARNATION] || request[ANN_BEHOLD_DEFINITION]) {
            fail(state.header, ERR_COMMAND);
            return false;
        }
        return true;
    }
    if (!slot) {
        if (request[ANN_BEHOLD_INCARNATION] || request[ANN_BEHOLD_DEFINITION]) {
            fail(state.header, ERR_COMMAND);
            return false;
        }
        if (cost.generic > 2147483647 - card[CARD_BEHOLD_GENERIC]) {
            fail(state.header, ERR_CAPACITY);
            return false;
        }
        cost.generic += card[CARD_BEHOLD_GENERIC];
        return true;
    }
    return validate_behold_witness(state, card[CARD_BEHOLD_SUBTYPE], slot,
        request[ANN_BEHOLD_INCARNATION], request[ANN_BEHOLD_DEFINITION], player, events);
}

// CR 601.2g precedes 601.2h: mana abilities cannot consume the
// permanent that the later nontargeted Behold cost needs. Payment bounds and
// source/ability identities have already been completely validated here.
__device__ bool behold_survives_mana_plan(
    const ActionState &state, const int *request, const int *payments) {
    int selected = request[ANN_BEHOLD_SLOT];
    if (!selected || state.objects[selected * OBJECT_WORDS + F_ZONE] != Z_BATTLEFIELD) {
        return true;
    }
    for (int offset = 0; offset < request[ANN_PLAN_COUNT]; ++offset) {
        const int *payment = payments + (request[ANN_PLAN_START] + offset) * PAYMENT_SOURCE_WORDS;
        if (payment[PAY_SLOT] != selected) {
            continue;
        }
        const int *ability = resolve_activated_ability(state, selected, payment[PAY_ABILITY],
            state.objects[selected * OBJECT_WORDS + F_CONTROLLER]);
        if (!ability || ability[ACTIVATION_SACRIFICE]) {
            fail(state.header, ERR_COMMAND);
            return false;
        }
    }
    return true;
}

__device__ void commit_behold(
    const ActionState &state, const int *request, int player, int instance) {
    commit_behold_witness(
        state, request[ANN_BEHOLD_SLOT], request[ANN_BEHOLD_DEFINITION], player, instance);
}

// Both atomic and resumed casts publish precisely the same 601.2i occurrence.
__device__ void publish_completed_cast(const ActionState &state, int *frame, const int *card) {
    int *header = state.header;
    int slot = frame[FR_SOURCE], player = frame[FR_CONTROLLER];
    const int *obj = state.objects + slot * OBJECT_WORDS;
    int *history = state.turn_objects + slot * TURN_OBJECT_WORDS;
    history[TO_CAST_LIFETIME] = obj[F_INCARNATION];
    history[TO_CAST_PLAYER] = player + 1;
    // CR 601.2i: only a completed CAST consumes grants, including resumed casts.
    // Every applicable grant binds this same spell, never successive spells.
    // Conversion reuses storage and cannot fail after costs have been committed.
    for (int index = 0; index < EFFECTS; ++index) {
        int *effect = state.effects + index * EFFECT_WORDS;
        if (effect[FX_ACTIVE] && effect[FX_KIND] == FX_KIND_LINKED_LAND_MANA &&
            frame[FR_CAST_ORIGIN] == Z_EXILE + 1 && effect[FX_POWER] == slot &&
            effect[FX_TOUGHNESS] == frame[FR_INCARNATION] - 1) {
            effect[FX_ACTIVE] = 0;
        }
        if (effect[FX_ACTIVE] && effect[FX_KIND] == FX_KIND_NEXT_SPELL_UNCOUNTERABLE &&
            effect[FX_TARGET] == -(player + 2) && effect[FX_TURN] == header[H_TURN]) {
            effect[FX_KIND] = FX_KIND_PROTECTED_STACK_SPELL;
            effect[FX_TARGET] = slot;
            effect[FX_INCARNATION] = frame[FR_INCARNATION];
            effect[FX_POWER] = frame[FR_INSTANCE];
        }
    }
    turn_event(
        header, state.events, EV_SPELL_CAST, slot, obj[F_INCARNATION], player, obj[F_CREATURE]);
    int *cast_event = state.events + (header[H_EVENT_COUNT] - 1) * EVENT_WORDS;
    cast_event[E_AMOUNT] = record_cast_ordinal(header, player, obj[F_CREATURE]);
    record_entry_types(state, slot, cast_event);
    cast_event[E_STACK_INSTANCE] = frame[FR_INSTANCE];
    const int *stats = state.stats + slot * STAT_WORDS;
    int subtypes = stats[STAT_INCARNATION] == obj[F_INCARNATION] ? stats[STAT_SUBTYPES] : -1;
    cast_event[CAST_EVENT_EQUIPMENT] =
        subtypes < 0 ? 0 : 1 + int((subtypes & SUBTYPE_EQUIPMENT) != 0);
    int controlled_creature = 1;
    int targets[TARGET_ROLES], incarnations[TARGET_ROLES];
    for (int role = 0; role < TARGET_ROLES; ++role) {
        targets[role] = frame[target_role_word(frame, role, FR_TARGET)];
        incarnations[role] = frame[target_role_word(frame, role, FR_TARGET_INCARNATION)];
    }
    for (int i = 0; i < TARGET_ROLES; ++i) {
        if (!live_source(state.objects, targets[i], incarnations[i], state.slots)) {
            continue;
        }
        const int *target = state.objects + targets[i] * OBJECT_WORDS;
        if (target[F_ZONE] != Z_BATTLEFIELD || target[F_CREATURE] == 0 ||
            (target[F_CONTROLLER] >= 0 && target[F_CONTROLLER] != player)) {
            continue;
        }
        if (target[F_CREATURE] == 1 && target[F_CONTROLLER] == player) {
            controlled_creature = 2;
            break;
        }
        controlled_creature = 0;
    }
    cast_event[CAST_EVENT_CONTROLLED_CREATURE_TARGET] = controlled_creature;
    // Freeze the complete cast's target qualification once, independently of
    // later target/control changes and of how many selected roles qualify.
    int opponent_target = 1;
    for (int i = 0; i < TARGET_ROLES; ++i) {
        int selected_player = target_player(targets[i]);
        if (selected_player >= 0 && selected_player != player) {
            opponent_target = 2;
            break;
        }
        if (!live_source(state.objects, targets[i], incarnations[i], state.slots)) {
            continue;
        }
        const int *target = state.objects + targets[i] * OBJECT_WORDS;
        if (target[F_ZONE] != Z_BATTLEFIELD || target[F_CREATURE] == 0 ||
            target[F_CONTROLLER] == player) {
            continue;
        }
        if (target[F_CREATURE] == 1 && target[F_CONTROLLER] == 1 - player) {
            opponent_target = 2;
            break;
        }
        opponent_target = 0;
    }
    cast_event[CAST_EVENT_OPPONENT_OR_CREATURE_TARGET] = opponent_target;
    publish_targeting(state, frame);
    trace(header, state.logs, T_CAST, slot, obj[F_INCARNATION], frame[FR_INSTANCE],
        card[CARD_DEFINITION], header[H_STACK_COUNT], header[H_BOUNDARY_GROUP], state.tracing);
}

// Additional cost choices are rule inputs, independent of targets and UI states.
// The caller chooses its base before reductions (601.2b/f). A selected
// alternative with no X, including no-mana cost, permits only X0 (107.3b).
// This does not grant a free-cast permission or infer X from a payment receipt.
__device__ bool select_spell_x_cost(
    int *header, const int *card, int x, int base_x_symbols, ManaCostView &cost) {
    if (x < 0 || base_x_symbols < 0 || (x && (!card[CARD_X_SYMBOLS] || !base_x_symbols))) {
        fail(header, ERR_COMMAND);
        return false;
    }
    long long generic = (long long)cost.generic + (long long)x * base_x_symbols;
    if (generic > 2147483647LL ||
        (long long)x * card[CARD_X_SYMBOLS] + card[CARD_MANA_VALUE] > 2147483647LL) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    cost.generic = (int)generic;
    return true;
}

__device__ bool select_additional_spell_cost(
    const ActionState &state, const int *card, const int *request, ManaCostView &cost) {
    if (!select_spell_x_cost(state.header, card, request[ANN_CHOSEN_X],
            request[ANN_BASE_COST] ? 0 : card[CARD_X_SYMBOLS], cost)) {
        return false;
    }
    int count = request[ANN_REPLICATE_COUNT];
    if (count < 0 || (count && !card[CARD_REPLICATE_GENERIC])) {
        fail(state.header, ERR_COMMAND);
        return false;
    }
    long long generic = (long long)cost.generic + (long long)count * card[CARD_REPLICATE_GENERIC];
    if (generic > 2147483647) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    cost.generic = (int)generic;
    int choice = request[ANN_COST_CHOICE];
    if (!card[CARD_SACRIFICE_OR_PAY_TYPES]) {
        if (choice || request[ANN_SACRIFICE_SLOT] || request[ANN_SACRIFICE_INCARNATION]) {
            fail(state.header, ERR_COMMAND);
            return false;
        }
        return true;
    }
    if (choice == SPELL_COST_CHOICE_SACRIFICE) {
        return true;
    }
    if (choice != SPELL_COST_CHOICE_PAY_GENERIC || request[ANN_SACRIFICE_SLOT] ||
        request[ANN_SACRIFICE_INCARNATION]) {
        fail(state.header, ERR_COMMAND);
        return false;
    }
    // The additional mana is part of the chosen cost BEFORE modifiers/locking.
    if (cost.generic > 2147483647 - card[CARD_SACRIFICE_OR_PAY_GENERIC]) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    cost.generic += card[CARD_SACRIFICE_OR_PAY_GENERIC];
    return true;
}

__device__ bool preflight_spell_sacrifice(const ActionState &state, const int *card,
    const int *request, int player, const int *payments, int &departures) {
    int types = request[ANN_COST_CHOICE] == SPELL_COST_CHOICE_SACRIFICE
                    ? card[CARD_SACRIFICE_OR_PAY_TYPES]
                    : 0;
    return validate_selected_sacrifice(
        state, request[ANN_SLOT], types, false, request, player, payments, departures);
}

__device__ void commit_spell_sacrifice(
    const ActionState &state, const int *card, const int *request, int player, int instance) {
    if (request[ANN_COST_CHOICE] == SPELL_COST_CHOICE_SACRIFICE) {
        commit_sacrifice(state.header, state.objects, state.events, request[ANN_SACRIFICE_SLOT],
            player, card[CARD_SACRIFICE_OR_PAY_ABILITY], instance, state.logs, state.tracing,
            state.source_info);
    }
}

__device__ void lock_announcement_cost(int *header, const int *request, const ManaCostView &cost) {
    header[H_ANNOUNCEMENT_BEHOLD_SLOT] = request[ANN_BEHOLD_SLOT];
    header[H_ANNOUNCEMENT_BEHOLD_INCARNATION] = request[ANN_BEHOLD_INCARNATION];
    header[H_ANNOUNCEMENT_BEHOLD_DEFINITION] = request[ANN_BEHOLD_DEFINITION];
    header[H_ANNOUNCEMENT_GENERIC] = cost.generic;
    for (int color = 0; color < MANA_TYPE_COUNT; ++color) {
        header[H_ANNOUNCEMENT_WHITE + color] = cost.colored[color];
    }
    header[H_ANNOUNCEMENT_HYBRID_MASK] = cost.hybrid_mask;
    header[H_ANNOUNCEMENT_HYBRID_COUNT] = cost.hybrid_count;
    header[H_ANNOUNCEMENT_COST_CHOICE] = request[ANN_COST_CHOICE];
    header[H_ANNOUNCEMENT_SACRIFICE_SLOT] = request[ANN_SACRIFICE_SLOT];
    header[H_ANNOUNCEMENT_SACRIFICE_INCARNATION] = request[ANN_SACRIFICE_INCARNATION];
    header[H_ANNOUNCEMENT_DISCARD_SLOT] = request[ANN_DISCARD_SLOT];
    header[H_ANNOUNCEMENT_DISCARD_INCARNATION] = request[ANN_DISCARD_INCARNATION];
}

// A finite staged constructor for ordinary fixed-mana printed abilities.
// Source movement remains a cost at COMPLETE; off-zone actors are owners.
// Ordinary atomic ANNOUNCE retains its wider additional/variable-cost coverage.
__device__ bool staged_activation_supported(const int *ability) {
    bool paid = ability[ACTIVATION_GENERIC] > 0 || ability[ACTIVATION_HYBRID_COUNT] > 0;
    for (int color = 0; color < MANA_TYPE_COUNT; ++color) {
        paid |= ability[ACTIVATION_WHITE + color] > 0;
    }
    int origin = ability[ACTIVATION_ZONE];
    int destination = ability[ACTIVATION_SOURCE_MOVE_TO];
    bool supported_origin =
        (origin == Z_BATTLEFIELD &&
            (destination < 0 || destination == Z_GRAVEYARD || destination == Z_EXILE)) ||
        (origin == Z_HAND && (destination == Z_GRAVEYARD || destination == Z_EXILE)) ||
        (origin == Z_GRAVEYARD && (destination < 0 || destination == Z_EXILE));
    return paid && ability[ACTIVATION_IMPLEMENTED] && ability[ACTIVATION_ABILITY] > 0 &&
           supported_origin && !ability[ACTIVATION_MANA] && !ability[ACTIVATION_GRANTING_ABILITY] &&
           !ability[ACTIVATION_SECONDARY_TARGET_FILTER] && !ability[ACTIVATION_TWO_BRID] &&
           !ability[ACTIVATION_SACRIFICE] && !ability[ACTIVATION_SELECTED_TAP_TYPES] &&
           !ability[ACTIVATION_SELECTED_TAP_COUNT] && !ability[ACTIVATION_LOYALTY] &&
           !ability[ACTIVATION_VARIABLE_LOYALTY];
}

// The completed ordinary activation has one maintained cost/event commit body.
// Staging creates its frame first; completion enters here only after native payment
// and the remaining source cost have both passed their own preflight.
__device__ void commit_nonmana_activation(const ActionState &state, const int *request, int player,
    int slot, const int *ability, int *frame, const int *payments,
    const DiscardPlan &discard_plan) {
    int *header = state.header;
    int activating_creature = state.objects[slot * OBJECT_WORDS + F_CREATURE];
    commit_payment(state, request, player, payments, slot);
    commit_exhaust_activation(state, slot, ability);
    if (ability[ACTIVATION_LOYALTY]) {
        commit_loyalty_activation(state, slot, player, ability, request[ANN_CHOSEN_X]);
    }
    if (ability[ACTIVATION_TAP_COST]) {
        commit_source_tap(state, slot, player);
    }
    commit_selected_tap_cost(state, ability, request, player);
    commit_source_move_cost(state, slot, ability, frame);
    commit_selected_sacrifice_cost(state, ability, request, player, frame[FR_INSTANCE]);
    commit_selected_graveyard_exile_cost(state, ability, request);
    if (ability[ACTIVATION_SELECTED_DISCARD]) {
        commit_selected_discard_cost(state, discard_plan, player, frame[FR_INSTANCE]);
    }
    turn_event(header, state.events, EV_ABILITY_ACTIVATED, slot, frame[FR_INCARNATION], player,
        activating_creature);
    state.events[(header[H_EVENT_COUNT] - 1) * EVENT_WORDS + E_ABILITY] = request[ANN_ABILITY];
    publish_targeting(state, frame);
    trace(header, state.logs, T_NONMANA_ACTIVATE, slot, frame[FR_INCARNATION], frame[FR_INSTANCE],
        request[ANN_ABILITY], header[H_STACK_COUNT], header[H_BOUNDARY_GROUP], state.tracing);
}

// These maintained bodies remain in main's existing rule unit. Only this
// native consumer imports their exact signatures; shared headers stay unchanged.
__device__ bool restricted_mana_permits(int restriction, const ManaUseView &use);
__device__ bool validate_restricted_spending(int *header, const int *request, int player,
    const int *available, const int *lots, const int *spends, int capacity, const ManaUseView &use);

// Derived current floating resources for the actual native payment context.
// No allocation is selected, and prospective ANN_PLAN production is excluded.
__device__ bool capture_mana_consumption(
    const ActionState &state, int player, const ManaUseView &use, int *facts) {
    if (use.spell && (use.origin < 0 || use.types < 0)) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    int available[MANA_TYPE_COUNT];
    for (int color = 0; color < MANA_TYPE_COUNT; ++color) {
        available[color] = state.mana[player * MANA_TYPE_COUNT + color];
        if (available[color] < 0) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
    }
    // Reuse the maintained lot validator before borrowing any lot color as an
    // index. A stored unrestricted or duplicate lot violates the native subset
    // representation; add_restricted_mana never creates either form.
    int checked[RESTRICTED_MANA_WORDS] = {};
    int occupied = 0;
    for (int index = 0; index < RESTRICTED_MANA_LOTS; ++index) {
        const int *lot = state.restricted_mana + index * RESTRICTED_LOT_WORDS;
        if (!lot[RML_AMOUNT]) {
            continue;
        }
        ++occupied;
        if (lot[RML_RESTRICTION] == MR_NONE ||
            !add_restricted_mana(state.header, checked, lot[RML_PLAYER], lot[RML_COLOR],
                lot[RML_RESTRICTION], lot[RML_AMOUNT])) {
            if (state.header[H_MODE] != M_ERROR) {
                fail(state.header, ERR_PROGRAM);
            }
            return false;
        }
    }
    int checked_count = 0;
    for (int index = 0; index < RESTRICTED_MANA_LOTS; ++index) {
        checked_count += checked[index * RESTRICTED_LOT_WORDS + RML_AMOUNT] != 0;
    }
    if (checked_count != occupied) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    long long represented[MANA_TYPE_COUNT] = {};
    for (int index = 0; index < RESTRICTED_MANA_LOTS; ++index) {
        const int *lot = state.restricted_mana + index * RESTRICTED_LOT_WORDS;
        if (lot[RML_AMOUNT] && lot[RML_PLAYER] == player) {
            represented[lot[RML_COLOR]] += lot[RML_AMOUNT];
            if (represented[lot[RML_COLOR]] > 2147483647) {
                fail(state.header, ERR_CAPACITY);
                return false;
            }
        }
    }
    // Zero spending selects no lots. This asks the same maintained predicate to
    // certify the aggregate/subset partition, not payment affordability.
    int empty[ANNOUNCEMENT_WORDS] = {};
    if (!validate_restricted_spending(state.header, empty, player, available, state.restricted_mana,
            state.restricted_spends, state.restricted_spend_capacity, use)) {
        return false;
    }
    facts[0] = use.spell;
    facts[1] = use.origin;
    facts[2] = use.types;
    facts[3] = restricted_mana_permits(MR_NONE, use);
    facts[4] = restricted_mana_permits(MR_NOT_HAND_SPELL, use);
    facts[5] = restricted_mana_permits(MR_NONCREATURE_SPELL, use);
    facts[6] = restricted_mana_permits(MR_PLANESWALKER_SPELL, use);
    for (int color = 0; color < MANA_TYPE_COUNT; ++color) {
        facts[7 + color] = available[color];
    }
    for (int index = 0; index < RESTRICTED_MANA_LOTS; ++index) {
        const int *lot = state.restricted_mana + index * RESTRICTED_LOT_WORDS;
        int *output = facts + 7 + MANA_TYPE_COUNT + index * (RESTRICTED_LOT_WORDS + 1);
        for (int word = 0; word < RESTRICTED_LOT_WORDS; ++word) {
            output[word] = lot[word];
        }
        bool own = lot[RML_AMOUNT] && lot[RML_PLAYER] == player;
        output[RESTRICTED_LOT_WORDS] =
            own && restricted_mana_permits(lot[RML_RESTRICTION], use) ? lot[RML_AMOUNT] : 0;
        if (own) {
            facts[7 + lot[RML_COLOR]] -= lot[RML_AMOUNT];
        }
    }
    return true;
}

// Read-only query progress, internal to this maintained announcement body. This
// is not a partial acceptance: only a full preflight can certify an action.
struct CastTargetPrelude {
    bool reached;
    int filters[TARGET_ROLES];
    int distinct;
    int selected_modes;
};

// Maintained ordinary announcement transaction, unchanged by split extraction.
__device__ bool execute_announcement(const ActionState &state, const int *request, int player,
    const int *payments, int payment_capacity, const int *observations, bool staged, bool commit,
    int *invoice, int *mana_facts, int *consumption, CastTargetPrelude *target_prelude = nullptr,
    bool payable_invoice = true) {
    if (target_prelude) {
        target_prelude->reached = false;
    }
    int *header = state.header;
    if (!header[H_ACTIONS_KNOWN]) {
        fail(header, ERR_UNKNOWN);
        return false;
    }
    bool continuing = header[H_MODE] == M_ANNOUNCEMENT;
    bool resolution_cast = resolution_cast_permitted(state, request, player);
    bool copy_cast = resolution_cast && header[H_CHOICE_KIND] == CHOICE_KIND_RESOLUTION_COPY_CAST;
    if ((header[H_MODE] != M_PRIORITY && header[H_MODE] != M_ACTION_OBSERVATION && !continuing &&
            !resolution_cast) ||
        (!resolution_cast && player != header[H_PRIORITY]) || player < 0 ||
        player >= PLAYER_COUNT ||
        (staged && request[ANN_KIND] != ANN_KIND_CAST && request[ANN_KIND] != ANN_KIND_ACTIVATE)) {
        fail(header, ERR_COMMAND);
        return false;
    }
    int kind = request[ANN_KIND], slot = request[ANN_SLOT];
    if ((staged && (request[ANN_CONVOKE_START] || request[ANN_CONVOKE_COUNT])) ||
        ((kind != ANN_KIND_CAST && kind != ANN_KIND_ACTIVATE &&
             (request[ANN_CHOSEN_X] || request[ANN_TWO_BRID_COLORED])) ||
            (kind != ANN_KIND_CAST && (request[ANN_REPLICATE_COUNT] || request[ANN_CONVOKE_START] ||
                                          request[ANN_CONVOKE_COUNT])))) {
        fail(header, ERR_COMMAND);
        return false;
    }
    if (continuing && (staged || kind != ANN_KIND_ACTIVATE)) {
        fail(header, ERR_COMMAND);
        return false;
    }
    if (request[ANN_SACRIFICE_START] || request[ANN_SACRIFICE_COUNT]) {
        fail(header, ERR_COMMAND);
        return false;
    }
    if ((kind != ANN_KIND_CAST && (request[ANN_COST_CHOICE] || request[ANN_BASE_COST])) ||
        (kind != ANN_KIND_CAST && kind != ANN_KIND_PLAY_LAND &&
            (request[ANN_BEHOLD_SLOT] || request[ANN_BEHOLD_INCARNATION] ||
                request[ANN_BEHOLD_DEFINITION]))) {
        fail(header, ERR_COMMAND);
        return false;
    }
    if (kind != ANN_KIND_ACTIVATE &&
        (request[ANN_TAP_FIRST_SLOT] || request[ANN_TAP_FIRST_INCARNATION] ||
            request[ANN_TAP_SECOND_SLOT] || request[ANN_TAP_SECOND_INCARNATION])) {
        fail(header, ERR_COMMAND);
        return false;
    }
    if (continuing) {
        for (int word = ANN_PLAN_START; word < ANNOUNCEMENT_WORDS; ++word) {
            if (word != ANN_MANA_CHOICE && request[word]) {
                fail(header, ERR_COMMAND);
                return false;
            }
        }
    }
    int incarnation = request[ANN_INCARNATION];
    if ((kind != ANN_KIND_ACTIVATE && kind != ANN_KIND_CAST &&
            (request[ANN_SACRIFICE_SLOT] || request[ANN_SACRIFICE_INCARNATION])) ||
        (kind != ANN_KIND_ACTIVATE && kind != ANN_KIND_CAST &&
            (request[ANN_DISCARD_SLOT] || request[ANN_DISCARD_INCARNATION]))) {
        fail(header, ERR_COMMAND);
        return false;
    }
    if (slot <= 0 || slot >= state.slots ||
        state.objects[slot * OBJECT_WORDS + F_INCARNATION] != incarnation) {
        fail(header, ERR_STALE);
        return false;
    }
    int *obj = state.objects + slot * OBJECT_WORDS;
    int definition = obj[F_DEFINITION];
    bool observed = false;
    int prepared = kind == ANN_KIND_CAST
                       ? prepared_source(state.objects, state.turn_objects, slot, state.slots)
                       : 0;
    int prepared_incarnation =
        prepared ? state.objects[prepared * OBJECT_WORDS + F_INCARNATION] : 0;
    const int cast_origin = obj[F_ZONE] + 1;
    const bool flashback = kind == ANN_KIND_CAST && obj[F_ZONE] == Z_GRAVEYARD;
    const bool hand_activation = kind == ANN_KIND_ACTIVATE && obj[F_ZONE] == Z_HAND;
    const bool exile_play =
        (kind == ANN_KIND_CAST || kind == ANN_KIND_PLAY_LAND) &&
        exile_play_permitted(header, state.objects, state.slots, slot, incarnation, player);
    int linked_cast = kind == ANN_KIND_CAST && obj[F_ZONE] == Z_EXILE
                          ? linked_exile_cast_permitted(state, slot, incarnation, player)
                          : 0;
    bool independent_exile_cast = false;
    if (kind == ANN_KIND_CAST && obj[F_ZONE] == Z_EXILE) {
        for (int index = 0; index < EFFECTS; ++index) {
            const int *permission = state.effects + index * EFFECT_WORDS;
            independent_exile_cast |=
                permission[FX_ACTIVE] && permission[FX_KIND] == FX_KIND_EXILE_CAST_PERMISSION &&
                permission[FX_TARGET] == slot && permission[FX_INCARNATION] == incarnation &&
                permission[FX_POWER] == player;
        }
    }
    if (linked_cast < 0 && !independent_exile_cast) {
        fail(header, ERR_UNKNOWN);
        return false;
    }
    if (kind == ANN_KIND_PLAY_LAND || kind == ANN_KIND_CAST || hand_activation) {
        if (!exile_play && !resolution_cast && !linked_cast && !independent_exile_cast &&
            (prepared ? state.objects[prepared * OBJECT_WORDS + F_CONTROLLER] != player
                      : (obj[F_ZONE] != Z_HAND && !flashback) || obj[F_OWNER] != player)) {
            fail(header, ERR_COMMAND);
            return false;
        }
        if (header[H_ACTION_OBSERVATION_INDEX] < header[H_ACTION_OBSERVATION_COUNT]) {
            const int *input =
                observations + header[H_ACTION_OBSERVATION_INDEX] * ACTION_OBSERVATION_WORDS;
            observed = input[ACTION_OBS_KIND] == kind && input[ACTION_OBS_SLOT] == slot &&
                       input[ACTION_OBS_INCARNATION] == incarnation;
            if (observed) {
                if (input[ACTION_OBS_DEFINITION] <= 0 ||
                    (definition > 0 && definition != input[ACTION_OBS_DEFINITION])) {
                    fail(header, ERR_COMMAND);
                    return false;
                }
                definition = input[ACTION_OBS_DEFINITION];
            }
        }
        if (definition < 0) {
            header[H_MODE] = M_ACTION_OBSERVATION;
            return false;
        }
    }
    const int *card = card_definition(state, definition);
    const bool needs_printed_card = kind != ANN_KIND_ACTIVATE;
    if (!card && needs_printed_card) {
        fail(header, ERR_UNSUPPORTED);
        return false;
    }
    if (copy_cast) {
        bool unselected = staged && card[CARD_SACRIFICE_OR_PAY_TYPES] &&
                          request[ANN_COST_CHOICE] == SPELL_COST_CHOICE_UNSELECTED &&
                          request[ANN_BASE_COST] == 0;
        if ((!unselected && request[ANN_BASE_COST] != 1) || request[ANN_CHOSEN_X] ||
            card[CARD_MANA_VALUE] < 0 || card[CARD_MANA_VALUE] >= header[H_CARD_COPY_BUDGET] ||
            obj[F_SPELL_COPY] != COPY_KIND_CARD || obj[F_OWNER] != player) {
            fail(header, ERR_COMMAND);
            return false;
        }
    }
    // A reciprocal lifetime link grants permission only for this source's
    // declared inset profile. Different printings can share a name/cost/program.
    if (prepared) {
        int source_definition = state.objects[prepared * OBJECT_WORDS + F_DEFINITION];
        const int *source_card = card_definition(state, source_definition);
        if (source_definition <= 0) {
            fail(header, ERR_UNKNOWN);
            return false;
        }
        if (!source_card || source_card[CARD_PREPARED_FACE] != definition) {
            fail(header, ERR_COMMAND);
            return false;
        }
    }
    ManaSourceActivation mana_output;
    ManaUseView consumption_use(false, -1, -1);
    // A live granted ability supplies its own cost/program. Its recipient need
    // not have an unrelated printed cast descriptor in this finite catalog.
    ManaCostView activation_cost = {};
    int activation_colored[MANA_TYPE_COUNT];
    ManaCostView cast_cost = {};
    if (card) {
        cast_cost = card_mana_cost(card);
    }
    int cast_two_brid = card ? card[CARD_TWO_BRID] : 0;
    int cast_colored[MANA_TYPE_COUNT];
    bool intrinsic_flashback = false;
    if (!flashback && request[ANN_FLASHBACK_OPTION]) {
        fail(header, ERR_COMMAND);
        return false;
    }
    if (flashback) {
        bool granted = false;
        for (int index = 0; index < EFFECTS; ++index) {
            const int *effect = state.effects + index * EFFECT_WORDS;
            granted |= effect[FX_ACTIVE] &&
                       effect[FX_KIND] == FX_KIND_GRAVEYARD_MANA_COST_FLASHBACK &&
                       effect[FX_TARGET] == slot && effect[FX_INCARNATION] == incarnation &&
                       effect[FX_TURN] == header[H_TURN];
        }
        int option = request[ANN_FLASHBACK_OPTION];
        if (option < FLASHBACK_OPTION_DEFAULT || option > FLASHBACK_OPTION_MANA_COST_GRANT) {
            fail(header, ERR_COMMAND);
            return false;
        }
        intrinsic_flashback = option == FLASHBACK_OPTION_INTRINSIC ||
                              (option == FLASHBACK_OPTION_DEFAULT && card[CARD_FLASHBACK]);
        if ((intrinsic_flashback ? !card[CARD_FLASHBACK] : !granted) ||
            (card[CARD_KIND] != CARD_KIND_INSTANT && card[CARD_KIND] != CARD_KIND_SORCERY)) {
            fail(header, ERR_COMMAND);
            return false;
        }
        if (intrinsic_flashback) {
            cast_two_brid = card[CARD_FLASHBACK_TWO_BRID];
            cast_cost = {card[CARD_FLASHBACK_GENERIC], card + CARD_FLASHBACK_WHITE,
                card[CARD_FLASHBACK_HYBRID_MASK], card[CARD_FLASHBACK_HYBRID_COUNT]};
        } else if (!card[CARD_MANA_COST_PRESENT]) {
            fail(header, ERR_COMMAND);
            return false;
        }
    }
    int free_colored[MANA_TYPE_COUNT];
    if (request[ANN_BASE_COST]) {
        if (kind != ANN_KIND_CAST || prepared || (resolution_cast && !copy_cast) ||
            !select_spell_base(
                state, card, request, player, obj[F_ZONE], cast_cost, free_colored)) {
            if (header[H_MODE] != M_ERROR) {
                fail(header, ERR_COMMAND);
            }
            return false;
        }
        cast_two_brid = 0;
    }
    int cast_program = card ? card[CARD_PROGRAM] : 0;
    int cast_target_filter = card ? card[CARD_TARGET_FILTER] : 0;
    int cast_secondary_target_filter = 0;
    int cast_targets_distinct = 0;
    int cast_selected_modes = 0;
    int cast_filters[TARGET_ROLES] = {};
    int cast_related[TARGET_ROLES] = {};
    if (kind != ANN_KIND_CAST && kind != ANN_KIND_ACTIVATE &&
        (request[ANN_SECONDARY_TARGET] || request[ANN_SECONDARY_TARGET_INCARNATION])) {
        fail(header, ERR_COMMAND);
        return false;
    }
    if (kind != ANN_KIND_CAST) {
        for (int role = 2; role < TARGET_ROLES; ++role) {
            if (request[announcement_target_word(role, false)] ||
                request[announcement_target_word(role, true)]) {
                fail(header, ERR_COMMAND);
                return false;
            }
        }
    }
    int needed_events = 0;
    int behold_events = 0;
    int related_instance = 0;
    int secondary_related_instance = 0;
    int tapped_on_entry = 0;
    const int *ability = nullptr;
    DiscardPlan discard_plan = {};
    bool stack_action = kind == ANN_KIND_CAST;
    // A proposal can precede both target selection and additional-cost choice.
    // Negative generic is an explicit UNLOCKED frontier, never a mana total.
    bool proposal = staged && card && card[CARD_SACRIFICE_OR_PAY_TYPES] &&
                    request[ANN_COST_CHOICE] == SPELL_COST_CHOICE_UNSELECTED;
    if (kind == ANN_KIND_PLAY_LAND) {
        if (card[CARD_KIND] != CARD_KIND_LAND || !sorcery_timing(header, player) ||
            header[H_LANDS_PLAYED0 + player] >= header[H_LAND_LIMIT0 + player]) {
            fail(header, ERR_COMMAND);
            return false;
        }
        needed_events = 2;
    } else if (kind == ANN_KIND_ACTIVATE) {
        ability = hand_activation
                      ? activated_ability(state, definition, request[ANN_ABILITY])
                      : resolve_activated_ability(state, slot, request[ANN_ABILITY], player);
        if (!ability) {
            if (header[H_MODE] != M_ERROR) {
                fail(header, ERR_UNSUPPORTED);
            }
            return false;
        }
        if (!card && !ability[ACTIVATION_GRANTING_ABILITY]) {
            fail(header, ERR_UNSUPPORTED);
            return false;
        }
        if (staged && !staged_activation_supported(ability)) {
            fail(header, ERR_UNSUPPORTED);
            return false;
        }
        if (staged) {
            // Source/color choices and spending belong after the native frame and
            // invoice exist. A staged invoice alone never proves affordability.
            if (request[ANN_PLAN_START] || request[ANN_PLAN_COUNT] ||
                request[ANN_RESTRICTED_START] || request[ANN_RESTRICTED_COUNT]) {
                fail(header, ERR_COMMAND);
                return false;
            }
            for (int color = 0; color < MANA_TYPE_COUNT; ++color) {
                if (request[ANN_WHITE + color]) {
                    fail(header, ERR_COMMAND);
                    return false;
                }
            }
        }
        if (request[ANN_CHOSEN_X] < 0 ||
            (request[ANN_CHOSEN_X] && !ability[ACTIVATION_VARIABLE_LOYALTY])) {
            fail(header, ERR_COMMAND);
            return false;
        }
        int action = ability[ACTIVATION_MANA] ? ACTION_ACTIVATE_MANA : ACTION_ACTIVATE_NONMANA;
        if (!action_permitted(state.source_info->effects, header, state.objects, state.stats,
                state.stack, state.subscriptions, player, action, state.slots)) {
            if (header[H_MODE] != M_ERROR) {
                fail(header, ERR_COMMAND);
            }
            return false;
        }
        if (continuing && !ability[ACTIVATION_MANA]) {
            fail(header, ERR_COMMAND);
            return false;
        }
        if (!ability[ACTIVATION_IMPLEMENTED]) {
            fail(header, ERR_UNSUPPORTED);
            return false;
        }
        if (obj[F_ZONE] >= 0 && obj[F_ZONE] != ability[ACTIVATION_ZONE]) {
            fail(header, ERR_COMMAND);
            return false;
        }
        int actor = obj[F_ZONE] == Z_BATTLEFIELD ? obj[F_CONTROLLER] : obj[F_OWNER];
        if (obj[F_ZONE] < 0 || actor < 0 || actor >= PLAYER_COUNT) {
            fail(header, ERR_UNKNOWN);
            return false;
        }
        if (actor != player) {
            fail(header, ERR_COMMAND);
            return false;
        }
        if (ability[ACTIVATION_SORCERY_ONLY] && !sorcery_timing(header, player)) {
            fail(header, ERR_COMMAND);
            return false;
        }
        if (obj[F_ZONE] == Z_GRAVEYARD && (obj[F_TOKEN] != 0 || obj[F_SPELL_COPY] != 0)) {
            fail(header, obj[F_TOKEN] < 0 || obj[F_SPELL_COPY] < 0 ? ERR_UNKNOWN : ERR_COMMAND);
            return false;
        }
        if (ability[ACTIVATION_OWN_TURN_ONLY] && header[H_ACTIVE] != player) {
            fail(header, ERR_COMMAND);
            return false;
        }
        // CR 602.2b/601.2e: restrictions precede all cost movement. The
        // selected sacrifice cannot provide the seventh card retroactively.
        if (ability[ACTIVATION_GRAVEYARD_THRESHOLD_MINIMUM]) {
            const ContinuousRulesView rules = {state.source_info->effects, state.objects,
                state.subscriptions, header[H_SUBSCRIPTION_COUNT], state.slots, state.stats};
            int eligible = current_zone_card_threshold(
                rules, player, Z_GRAVEYARD, ability[ACTIVATION_GRAVEYARD_THRESHOLD_MINIMUM]);
            if (eligible != 1) {
                fail(header, eligible < 0 ? ERR_UNKNOWN : ERR_COMMAND);
                return false;
            }
        }
        if (ability[ACTIVATION_REQUIRES_COMPLETED_LOOK]) {
            int eligible = player_looked_this_turn(state.look_history, state.look_known, player);
            if (eligible != 1) {
                fail(header, eligible < 0 ? ERR_UNKNOWN : ERR_COMMAND);
                return false;
            }
        }
        if (ability[ACTIVATION_REQUIRES_OPPONENT_NONCOMBAT_DAMAGE]) {
            int eligible = header[H_NONCOMBAT_DAMAGE_RECEIVED0 + 1 - player];
            if (eligible != 1) {
                fail(header, eligible < 0 ? ERR_UNKNOWN : ERR_COMMAND);
                return false;
            }
        }
        if (ability[ACTIVATION_MANA]) {
            if (request[ANN_TWO_BRID_COLORED] || ability[ACTIVATION_TWO_BRID]) {
                fail(header, ERR_UNSUPPORTED);
                return false;
            }
            if (request[ANN_SACRIFICE_SLOT] || request[ANN_SACRIFICE_INCARNATION] ||
                request[ANN_DISCARD_SLOT] || request[ANN_DISCARD_INCARNATION] ||
                request[ANN_TAP_FIRST_SLOT] || request[ANN_TAP_FIRST_INCARNATION] ||
                request[ANN_TAP_SECOND_SLOT] || request[ANN_TAP_SECOND_INCARNATION]) {
                fail(header, ERR_COMMAND);
                return false;
            }
            if (!prepare_mana_source(state, slot, incarnation, request[ANN_ABILITY], player,
                    request[ANN_MANA_CHOICE], mana_output)) {
                return false;
            }
            int restricted[RESTRICTED_MANA_WORDS];
            copy_restricted_mana(state.restricted_mana, restricted);
            if (mana_output.amount &&
                !add_restricted_mana(header, restricted, player, mana_output.color,
                    mana_output.restriction, mana_output.amount)) {
                return false;
            }
            if (!validate_mana_source_pool(
                    state, player, mana_output.color, mana_output.amount, mana_output.red_bonus) ||
                !preflight_source_fact_space(*state.source_info, mana_output.departure_facts)) {
                if (header[H_MODE] != M_ERROR) {
                    fail(header, ERR_CAPACITY);
                }
                return false;
            }
            needed_events = mana_output.events;
        } else {
            stack_action = true;
            if (ability[ACTIVATION_LOYALTY] &&
                !validate_loyalty_activation(state, slot, player, ability, request[ANN_CHOSEN_X])) {
                return false;
            }
            if (!validate_exhaust_activation(state, slot, ability)) {
                return false;
            }
            int secondary_request[ANNOUNCEMENT_WORDS];
            for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
                secondary_request[word] = request[word];
            }
            secondary_request[ANN_TARGET] = request[ANN_SECONDARY_TARGET];
            secondary_request[ANN_TARGET_INCARNATION] = request[ANN_SECONDARY_TARGET_INCARNATION];
            if ((ability[ACTIVATION_TARGETS_DISTINCT] && request[ANN_TARGET] > 0 &&
                    request[ANN_TARGET] == request[ANN_SECONDARY_TARGET]) ||
                (!ability[ACTIVATION_SECONDARY_TARGET_FILTER] &&
                    (request[ANN_SECONDARY_TARGET] || request[ANN_SECONDARY_TARGET_INCARNATION])) ||
                !validate_action_target(state, secondary_request, player,
                    ability[ACTIVATION_SECONDARY_TARGET_FILTER], secondary_related_instance)) {
                if (header[H_MODE] != M_ERROR) {
                    fail(header, ERR_COMMAND);
                }
                return false;
            }
            SourceInfoState planned_info = *state.source_info;
            planned_info.prospective_source = slot;
            planned_info.prospective_incarnation = incarnation;
            planned_info.prospective_program = ability[ACTIVATION_PROGRAM];
            ActionState planned_state = state;
            planned_state.source_info = &planned_info;
            int payment_departures = 0;
            activation_cost = ability_mana_cost(ability);
            if (!validate_action_target(
                    state, request, player, ability[ACTIVATION_TARGET_FILTER], related_instance) ||
                !select_two_brid_cost(header, ability[ACTIVATION_TWO_BRID],
                    request[ANN_TWO_BRID_COLORED], activation_cost, activation_colored) ||
                !total_activation_mana_cost(state, ability, request, activation_cost) ||
                (!staged &&
                    !validate_payment(planned_state, request, player, payments, payment_capacity,
                        activation_cost, needed_events, &payment_departures, consumption_use)) ||
                !validate_activation_tap_cost(state, slot, ability, request, player, payments) ||
                !validate_selected_tap_cost(state, slot, ability, request, player, payments) ||
                !validate_selected_sacrifice_cost(
                    planned_state, slot, ability, request, player, payments, payment_departures) ||
                !validate_selected_graveyard_exile_cost(
                    planned_state, slot, ability, request, player, payment_departures) ||
                !validate_source_move_cost(planned_state, slot, ability, payment_departures,
                    observed && hand_activation && card
                        ? int((card[CARD_TYPES] & TYPE_CREATURE) != 0)
                        : -1) ||
                !validate_selected_discard_cost(planned_state, ability[ACTIVATION_SELECTED_DISCARD],
                    request, player, payment_departures, discard_plan)) {
                return false;
            }
            needed_events +=
                1 + (ability[ACTIVATION_TARGET_FILTER] != 0 && request[ANN_TARGET] > 0) +
                (ability[ACTIVATION_SECONDARY_TARGET_FILTER] != 0 &&
                    request[ANN_SECONDARY_TARGET] > 0) +
                (ability[ACTIVATION_LOYALTY] ? 2 : 0) + source_move_cost_events(ability) +
                ability[ACTIVATION_TAP_COST] + ability[ACTIVATION_SELECTED_TAP_COUNT] +
                (ability[ACTIVATION_SELECTED_SACRIFICE_TYPES] ? 2 : 0) +
                (ability[ACTIVATION_SELECTED_DISCARD] ? 2 : 0) +
                ability[ACTIVATION_SELECTED_OTHER_GRAVEYARD_CREATURE_EXILE];
        }
    } else if (kind == ANN_KIND_CAST) {
        consumption_use = {true, obj[F_ZONE], card[CARD_TYPES]};
        if (!select_spell_mode(state, definition, request[ANN_ABILITY], cast_program,
                cast_target_filter, cast_secondary_target_filter, cast_targets_distinct,
                cast_selected_modes)) {
            return false;
        }
        cast_filters[0] = cast_target_filter;
        cast_filters[1] = cast_secondary_target_filter;
        for (int index = 0; index < state.spell_mode_count; ++index) {
            const int *mode = state.spell_modes + index * SPELL_MODE_WORDS;
            if (mode[SPELL_MODE_DEFINITION] == definition && !mode[SPELL_MODE_TRIGGER_PARENT] &&
                mode[SPELL_MODE_SELECTION] == request[ANN_ABILITY]) {
                for (int role = 0; role < TARGET_ROLES; ++role) {
                    cast_filters[role] = spell_mode_target_filter(mode, role);
                }
                break;
            }
        }
        if (card[CARD_TOKEN] || obj[F_TOKEN] ||
            (card[CARD_CAST_PROFILE] == CAST_PROFILE_PREPARED_ONLY && !prepared)) {
            if (header[H_MODE] != M_ERROR) {
                fail(header, ERR_COMMAND);
            }
            return false;
        }
        if (!graveyard_cast_permitted(state, card, player) ||
            !action_permitted(state.source_info->effects, header, state.objects, state.stats,
                state.stack, state.subscriptions, player, ACTION_CAST, state.slots) ||
            (!ordinary_permanent_kind(card[CARD_KIND]) && card[CARD_KIND] != CARD_KIND_INSTANT &&
                card[CARD_KIND] != CARD_KIND_SORCERY) ||
            (!resolution_cast && card[CARD_KIND] != CARD_KIND_INSTANT && !card[CARD_FLASH] &&
                !sorcery_timing(header, player))) {
            if (header[H_MODE] != M_ERROR) {
                fail(header, ERR_COMMAND);
            }
            return false;
        }
        if (!(card[CARD_TYPES] & TYPE_CREATURE) && !can_record_noncreature_cast(header, player)) {
            return false;
        }
        if (target_prelude && !proposal) {
            // Source, selected declaration, origin, action permissions and timing
            // have passed the same ordinary preflight. Target/cost completion is
            // still unaccepted. Preserve this frontier before any target probe.
            target_prelude->reached = true;
            for (int role = 0; role < TARGET_ROLES; ++role) {
                target_prelude->filters[role] = cast_filters[role];
            }
            target_prelude->distinct = cast_targets_distinct;
            target_prelude->selected_modes = cast_selected_modes;
        }
        if (proposal) {
            for (int word = ANN_PLAN_START; word < ANNOUNCEMENT_WORDS; ++word) {
                if (word != ANN_MANA_CHOICE && request[word]) {
                    fail(header, ERR_COMMAND);
                    return false;
                }
            }
            cast_cost.generic = -1;
            needed_events = 1;
        } else {
            for (int role = 1; role < TARGET_ROLES; ++role) {
                int selected_request[ANNOUNCEMENT_WORDS];
                for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
                    selected_request[word] = request[word];
                }
                selected_request[ANN_TARGET] = request[announcement_target_word(role, false)];
                selected_request[ANN_TARGET_INCARNATION] =
                    request[announcement_target_word(role, true)];
                if ((role == 1 && cast_targets_distinct && request[ANN_TARGET] > 0 &&
                        request[ANN_TARGET] == selected_request[ANN_TARGET]) ||
                    !validate_action_target(
                        state, selected_request, player, cast_filters[role], cast_related[role])) {
                    if (header[H_MODE] != M_ERROR) {
                        fail(header, ERR_COMMAND);
                    }
                    return false;
                }
            }
            // The chosen discard remains in hand until successful COMPLETE.
            // Native preflight above/below validates it without disclosure.
            if (staged && (request[ANN_PLAN_COUNT] || request[ANN_RESTRICTED_COUNT])) {
                fail(header, ERR_UNSUPPORTED);
                return false;
            }
            if (staged) {
                for (int color = 0; color < MANA_TYPE_COUNT; ++color) {
                    if (request[ANN_WHITE + color]) {
                        fail(header, ERR_COMMAND);
                        return false;
                    }
                }
            }
            int payment_departures = 0, convoke_events = 0;
            int payable_colored[MANA_TYPE_COUNT];
            ManaCostView payable_cost = cast_cost;
            if (!validate_action_target(
                    state, request, player, cast_target_filter, related_instance) ||
                !select_two_brid_cost(header, cast_two_brid, request[ANN_TWO_BRID_COLORED],
                    cast_cost, cast_colored) ||
                !select_additional_spell_cost(state, card, request, cast_cost) ||
                !preflight_behold(state, card, request, player, cast_cost, behold_events) ||
                !total_spell_mana_cost(state, card, player, cast_cost) ||
                (!staged &&
                    !preflight_convoke(state, card, request, player, payments, payment_capacity,
                        cast_cost, payable_cost, payable_colored, convoke_events)) ||
                (!staged &&
                    !payable_any_type(state, linked_cast == 1, payable_cost, payable_colored)) ||
                (!staged &&
                    !validate_payment(state, request, player, payments, payment_capacity,
                        payable_cost, needed_events, &payment_departures, consumption_use)) ||
                !preflight_spell_sacrifice(
                    state, card, request, player, payments, payment_departures) ||
                !behold_survives_mana_plan(state, request, payments) ||
                !validate_selected_discard_cost(state,
                    intrinsic_flashback ? card[CARD_FLASHBACK_SELECTED_DISCARD] : 0, request,
                    player, payment_departures, discard_plan)) {
                return false;
            }
            needed_events +=
                convoke_events + (staged ? 0 : behold_events) +
                (intrinsic_flashback && card[CARD_FLASHBACK_SELECTED_DISCARD] ? 2 : 0) + 2 +
                (cast_target_filter != 0 && request[ANN_TARGET] > 0) +
                (cast_secondary_target_filter != 0 && request[ANN_SECONDARY_TARGET] > 0) +
                (request[ANN_COST_CHOICE] == SPELL_COST_CHOICE_SACRIFICE ? 2 : 0);
            for (int role = 2; role < TARGET_ROLES; ++role) {
                needed_events +=
                    cast_filters[role] && request[announcement_target_word(role, false)] > 0;
            }
        }
    } else {
        fail(header, ERR_COMMAND);
        return false;
    }
    int needed = required_subscriptions(state, slot, definition);
    if (needed_events > EVENTS - (continuing ? header[H_EVENT_COUNT] : 0) ||
        needed > SUBSCRIPTIONS - header[H_SUBSCRIPTION_COUNT] || incarnation >= 2147483646 ||
        header[H_BOUNDARY_GROUP] == 2147483647 ||
        (stack_action &&
            (header[H_NEXT_INSTANCE] == 2147483647 || header[H_STACK_COUNT] >= QUEUE))) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    if (kind == ANN_KIND_PLAY_LAND &&
        (!can_allocate_timestamps(header, entry_timestamp_count(state, slot, card)) ||
            !prepare_entry_behold(state, slot, card, player) ||
            !determine_entry_tapped(state, card, player, tapped_on_entry) ||
            !validate_entry_counters(state, card, player) ||
            !validate_preparation_entry(state, slot, card) ||
            !prepare_entry_color(state, slot, card, player))) {
        return false;
    }
    if (kind == ANN_KIND_PLAY_LAND &&
        card[CARD_ENTRY_POLICY] == ENTRY_POLICY_TAPPED_UNLESS_BEHOLD &&
        needed_events + 1 > EVENTS) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    if (mana_facts && kind == ANN_KIND_ACTIVATE && ability && ability[ACTIVATION_MANA]) {
        mana_facts[0] = mana_output.color;
        mana_facts[1] = mana_output.amount;
        mana_facts[2] = mana_output.restriction;
        mana_facts[3] = mana_output.red_bonus;
        mana_facts[4] = ability[ACTIVATION_SACRIFICE];
    }
    if (invoice && (kind == ANN_KIND_CAST ||
                       (kind == ANN_KIND_ACTIVATE && ability && !ability[ACTIVATION_MANA]))) {
        // Capture the selected payable view, not the unchanged total that
        // commit locks below. Staged capture needs the same any-type view even
        // though it deliberately does not validate actual payment yet.
        const ManaCostView &cost = kind == ANN_KIND_CAST ? cast_cost : activation_cost;
        if (!capture_payable_invoice(state,
                payable_invoice && kind == ANN_KIND_CAST && linked_cast == 1, cost, invoice)) {
            return false;
        }
    }
    if (consumption &&
        (kind == ANN_KIND_CAST ||
            (kind == ANN_KIND_ACTIVATE && ability && !ability[ACTIVATION_MANA])) &&
        !capture_mana_consumption(state, player, consumption_use, consumption)) {
        return false;
    }
    if (!commit) {
        return true;
    }
    // Commit only after complete timing, source, cost and capacity validation.
    ++header[H_BOUNDARY_GROUP];
    if (!continuing) {
        begin_turn_events(header, CONT_PLACE_TRIGGERS);
    }
    header[H_ACTION_OBSERVATION_INDEX] += observed;
    header[H_PRIORITY_RETURN] = player;
    header[H_PASSES] = 0;
    if (kind == ANN_KIND_ACTIVATE) {
        if (observed) {
            // A public hand-ability announcement supplies the printed face at
            // this transaction, never in the earlier hidden-hand state.
            obj[F_DEFINITION] = obj[F_PRINTED_DEFINITION] = definition;
            obj[F_CREATURE] = obj[F_PRINTED_CREATURE] = (card[CARD_TYPES] & TYPE_CREATURE) != 0;
            bind_source_abilities(state, slot);
        }
        // A hand activation is now public and fully validated. Its printed
        // characteristics must be available to source LKI before discarding it;
        // no hidden card is disclosed or mutated during failed preflight.
        int *activating_stats = state.stats + slot * STAT_WORDS;
        if (ability[ACTIVATION_ZONE] == Z_HAND &&
            (activating_stats[STAT_INCARNATION] != incarnation ||
                !current_keywords_known(activating_stats))) {
            initialize_printed_characteristics(state, slot, card);
        }
        if (ability[ACTIVATION_MANA]) {
            commit_mana_source(state, slot, ability, mana_output.color, player, mana_output.amount,
                mana_output.red_bonus);
        } else {
            // CR 602.2a/b: capture the source and create the independent frame
            // before costs can move that source to a different lifetime.
            int *frame =
                push_action_frame(state, request, player, slot, ability[ACTIVATION_PROGRAM],
                    ability[ACTIVATION_TARGET_FILTER], false, related_instance);
            frame[FR_SECONDARY_TARGET_FILTER] = ability[ACTIVATION_SECONDARY_TARGET_FILTER];
            frame[FR_SECONDARY_TARGET] =
                !request[ANN_SECONDARY_TARGET] &&
                        optional_target(ability[ACTIVATION_SECONDARY_TARGET_FILTER])
                    ? TARGET_SELECTION_NONE
                    : request[ANN_SECONDARY_TARGET];
            frame[FR_SECONDARY_TARGET_INCARNATION] = request[ANN_SECONDARY_TARGET_INCARNATION];
            frame[FR_SECONDARY_RELATED_STACK_INSTANCE] = secondary_related_instance;
            if (staged) {
                header[H_ANNOUNCEMENT_FRAME] = frame[FR_INSTANCE];
                lock_announcement_cost(header, request, activation_cost);
                // The native source table is immutable and source-identity bound.
                // One-based avoids aliasing spell-only fields or a model ordinal.
                header[H_ANNOUNCEMENT_ACTIVATION_PROFILE] =
                    int((ability - state.activations) / ACTIVATION_WORDS) + 1;
                header[H_ANNOUNCEMENT_ANY_TYPE] = 0;
                header[H_ANNOUNCEMENT_PREPARED_SOURCE] = 0;
                header[H_ANNOUNCEMENT_PREPARED_INCARNATION] = 0;
                header[H_MODE] = M_ANNOUNCEMENT;
                return true;
            }
            commit_nonmana_activation(
                state, request, player, slot, ability, frame, payments, discard_plan);
        }
    } else {
        obj[F_DEFINITION] = obj[F_PRINTED_DEFINITION] = definition;
        obj[F_CREATURE] = obj[F_PRINTED_CREATURE] = (card[CARD_TYPES] & TYPE_CREATURE) != 0;
        if (kind == ANN_KIND_PLAY_LAND) {
            commit_entry_behold(state, slot, card, player, 0);
        }
        move_object(header, state.objects, state.events, slot,
            kind == ANN_KIND_CAST ? Z_STACK : Z_BATTLEFIELD, header[H_BOUNDARY_GROUP], state.logs,
            state.tracing, nullptr, false, tapped_on_entry);
        obj[F_CONTROLLER] = player;
        int *entry_event = state.events + (header[H_EVENT_COUNT] - 1) * EVENT_WORDS;
        entry_event[E_TURN_STEP] = header[H_TURN_STEP];
        entry_event[E_TURN] = header[H_TURN];
        if (kind == ANN_KIND_PLAY_LAND) {
            ++header[H_LANDS_PLAYED0 + player];
            initialize_permanent(state, slot, card);
            record_entry_types(state, slot, entry_event);
            turn_event(header, state.events, EV_LAND_PLAYED, slot, obj[F_INCARNATION], player, 0);
            trace(header, state.logs, T_LAND, slot, obj[F_INCARNATION], 0, player,
                header[H_LANDS_PLAYED0 + player], header[H_BOUNDARY_GROUP], state.tracing);
        } else {
            // Printed spell characteristics belong to its new stack lifetime.
            // This does not run any permanent-entry effects or histories.
            initialize_printed_characteristics(state, slot, card);
            state.stats[slot * STAT_WORDS + STAT_MANA_VALUE] +=
                request[ANN_CHOSEN_X] * card[CARD_X_SYMBOLS];
            bind_source_abilities(state, slot);
            if (flashback) {
                // The zone movement service clears this incarnation-bound tag.
                obj[F_EXILED_LINK] = STACK_LIFETIME_EXIT_EXILE;
                obj[F_EXILED_INCARNATION] = obj[F_INCARNATION];
            }
            if (!staged) {
                commit_payment(state, request, player, payments, slot);
                commit_convoke(state, request, player, payments);
            }
            int *frame = push_action_frame(state, request, player, slot, cast_program,
                cast_target_filter, true, related_instance);
            frame[FR_CAST_ORIGIN] = cast_origin;
            frame[FR_SELECTED_MODES] = cast_selected_modes;
            if (resolution_cast) {
                header[H_RESOLUTION_CAST_FRAME] = header[H_CHOICE_FRAME];
                finish_resolution_choice(header);
            }
            if (!staged) {
                commit_behold(state, request, player, frame[FR_INSTANCE]);
            }
            if (!staged) {
                commit_spell_sacrifice(state, card, request, player, frame[FR_INSTANCE]);
            }
            if (!staged && intrinsic_flashback && card[CARD_FLASHBACK_SELECTED_DISCARD]) {
                commit_selected_discard_cost(state, discard_plan, player, frame[FR_INSTANCE]);
            }
            frame[FR_SECONDARY_TARGET_FILTER] = cast_secondary_target_filter;
            frame[FR_SECONDARY_TARGET] =
                !request[ANN_SECONDARY_TARGET] && optional_target(cast_secondary_target_filter)
                    ? TARGET_SELECTION_NONE
                    : request[ANN_SECONDARY_TARGET];
            frame[FR_SECONDARY_TARGET_INCARNATION] = request[ANN_SECONDARY_TARGET_INCARNATION];
            frame[FR_SECONDARY_RELATED_STACK_INSTANCE] = secondary_related_instance;
            for (int role = 1; role < TARGET_ROLES; ++role) {
                int target = request[announcement_target_word(role, false)];
                frame[target_role_word(frame, role, FR_TARGET_FILTER)] = cast_filters[role];
                frame[target_role_word(frame, role, FR_TARGET)] =
                    !target && optional_target(cast_filters[role]) ? TARGET_SELECTION_NONE : target;
                frame[target_role_word(frame, role, FR_TARGET_INCARNATION)] =
                    request[announcement_target_word(role, true)];
                frame[target_role_word(frame, role, FR_RELATED_STACK_INSTANCE)] =
                    cast_related[role];
            }
            if (staged) {
                header[H_ANNOUNCEMENT_FRAME] = frame[FR_INSTANCE];
                lock_announcement_cost(header, request, cast_cost);
                header[H_ANNOUNCEMENT_ACTIVATION_PROFILE] = 0;
                header[H_ANNOUNCEMENT_ANY_TYPE] = linked_cast == 1;
                header[H_ANNOUNCEMENT_PREPARED_SOURCE] = prepared;
                header[H_ANNOUNCEMENT_PREPARED_INCARNATION] = prepared_incarnation;
                header[H_MODE] = M_ANNOUNCEMENT;
                return true;
            }
            // CR 601.2i/722.3c: only a successfully completed cast unprepares.
            consume_prepared_permission(state, prepared, prepared_incarnation);
            publish_completed_cast(state, frame, card);
            trace(header, state.logs, T_SPELL_COST, slot, obj[F_INCARNATION], frame[FR_INSTANCE],
                card[CARD_GENERIC], cast_cost.generic, header[H_BOUNDARY_GROUP], state.tracing);
            finish_resolution_cast(state);
        }
    }
    if (header[H_MODE] != M_ERROR) {
        // Immediate mana abilities finish before casting continues. Detect their
        // ordinary triggers without offering priority inside the transaction.
        header[H_EVENT] = header[H_SCAN] = 0;
        header[H_MODE] = M_MATCH;
    }
    return header[H_MODE] != M_ERROR;
}

// Execution and read-only query share the exact preflight above. The query's
// only writable preflight envelope is private; gameplay tensors remain borrowed.
__device__ bool announce_action(const ActionState &state, const int *request, int player,
    const int *payments, int payment_capacity, const int *observations, bool staged) {
    return execute_announcement(state, request, player, payments, payment_capacity, observations,
        staged, true, nullptr, nullptr, nullptr);
}

__device__ bool query_announcement(const ActionState &state, const int *request, int player,
    const int *payments, int payment_capacity, const int *observations, bool staged, int &error,
    int &mode) {
    int header[HEADER_WORDS];
    for (int word = 0; word < HEADER_WORDS; ++word) {
        header[word] = state.header[word];
    }
    SourceInfoState information = *state.source_info;
    information.header = header;
    ActionState query = state;
    query.header = header;
    query.source_info = &information;
    bool accepted = execute_announcement(query, request, player, payments, payment_capacity,
        observations, staged, false, nullptr, nullptr, nullptr);
    error = header[H_ERROR];
    mode = header[H_MODE];
    return accepted;
}

// CR601.2f/602.2b invoice from the same native preflight. Staged requests do
// not certify affordability; ordinary nonmana activations certify complete
// payment too, including a genuine zero cost. No printed-cost reimplementation.
__device__ bool query_announcement_invoice_view(const ActionState &state, const int *request,
    int player, const int *payments, int payment_capacity, const int *observations, bool staged,
    int &error, int &mode, int *invoice, bool payable) {
    for (int word = 0; word < MANA_TYPE_COUNT + 3; ++word) {
        invoice[word] = 0;
    }
    invoice[0] = -1; // Unavailable payable invoice, distinct from a known zero cost.
    if ((!staged && request[ANN_KIND] != ANN_KIND_ACTIVATE) ||
        (request[ANN_KIND] != ANN_KIND_CAST && request[ANN_KIND] != ANN_KIND_ACTIVATE)) {
        error = ERR_COMMAND;
        mode = M_ERROR;
        return false;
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
    bool accepted = execute_announcement(query, request, player, payments, payment_capacity,
        observations, staged, false, invoice, nullptr, nullptr, nullptr, payable);
    error = header[H_ERROR];
    mode = header[H_MODE];
    if (accepted && invoice[0] < 0) {
        error = ERR_COMMAND;
        mode = M_ERROR;
        return false;
    }
    return accepted;
}

__device__ bool query_announcement_invoice(const ActionState &state, const int *request, int player,
    const int *payments, int payment_capacity, const int *observations, bool staged, int &error,
    int &mode, int *invoice) {
    return query_announcement_invoice_view(state, request, player, payments, payment_capacity,
        observations, staged, error, mode, invoice, true);
}

__device__ bool query_announcement_locked_invoice(const ActionState &state, const int *request,
    int player, const int *payments, int payment_capacity, const int *observations, int &error,
    int &mode, int *invoice) {
    return query_announcement_invoice_view(state, request, player, payments, payment_capacity,
        observations, true, error, mode, invoice, false);
}

// Capture at native selected cost publication, with the exact context used by
// real payment validation. This remains a floating-resource snapshot only.
__device__ bool query_announcement_consumption(const ActionState &state, const int *request,
    int player, const int *payments, int payment_capacity, const int *observations, bool staged,
    int &error, int &mode, int *facts) {
    const int words = 7 + MANA_TYPE_COUNT + RESTRICTED_MANA_LOTS * (RESTRICTED_LOT_WORDS + 1);
    for (int word = 0; word < words; ++word) {
        facts[word] = -1;
    }
    if (request[ANN_KIND] != ANN_KIND_CAST && request[ANN_KIND] != ANN_KIND_ACTIVATE) {
        error = ERR_COMMAND;
        mode = M_ERROR;
        return false;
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
    int invoice[MANA_TYPE_COUNT + 3] = {};
    invoice[0] = -1;
    bool accepted = execute_announcement(query, request, player, payments, payment_capacity,
        observations, staged, false, invoice, nullptr, facts);
    if (accepted && (invoice[0] < 0 || facts[0] < 0)) {
        fail(header, ERR_COMMAND);
        accepted = false;
    }
    if (!accepted) {
        for (int word = 0; word < words; ++word) {
            facts[word] = -1;
        }
    }
    error = header[H_ERROR];
    mode = header[H_MODE];
    return accepted;
}

// Native target-domain enumeration includes object lifetimes, both players and
// live stack-instance identities. A stack array position is never an operand.
__device__ bool cast_target_candidate(
    const ActionState &state, int index, int &target, int &incarnation, int &error) {
    error = 0;
    if (index < 0) {
        error = ERR_COMMAND;
        return false;
    }
    int count = state.header[H_STACK_COUNT];
    if (count < 0 || count > QUEUE || state.slots > POLICY_PHYSICAL_SLOTS) {
        error = ERR_CAPACITY;
        return false;
    }
    if (index < state.slots) {
        target = index;
        incarnation = index ? state.objects[index * OBJECT_WORDS + F_INCARNATION] : 0;
        return true;
    }
    index -= state.slots;
    if (index < PLAYER_COUNT) {
        target = TARGET_SELECTION_PLAYER0 - index;
        incarnation = 0;
        return true;
    }
    index -= PLAYER_COUNT;
    if (index >= count) {
        return false;
    }
    const int *frame = state.stack + index * FRAME_WORDS;
    if (frame[FR_VALID] != 1 || frame[FR_INSTANCE] <= 0 || frame[FR_INSTANCE] > 2147483644) {
        error = frame[FR_INSTANCE] > 2147483644 ? ERR_CAPACITY : ERR_UNKNOWN;
        return false;
    }
    target = -3 - frame[FR_INSTANCE];
    incarnation = 0;
    return true;
}

// One native role probe; only the private envelope's failure words can change.
// The caller's source/epoch and every chosen earlier role remain in request.
__device__ bool first_cast_target(const ActionState &query, const int *request, int player,
    int filter, bool fixed, int actual, int actual_incarnation, int excluded, int &target,
    int &incarnation, int &uncertain_error, int &uncertain_mode) {
    int candidate[ANNOUNCEMENT_WORDS];
    for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
        candidate[word] = request[word];
    }
    int base_mode = query.header[H_MODE];
    int choices = fixed ? 1 : filter ? query.slots + PLAYER_COUNT + query.header[H_STACK_COUNT] : 1;
    for (int index = 0; index < choices; ++index) {
        int error = 0;
        if (fixed) {
            target = actual;
            incarnation = actual_incarnation;
        } else if (!cast_target_candidate(query, index, target, incarnation, error)) {
            if (error) {
                uncertain_error = error;
                uncertain_mode = M_ERROR;
            }
            continue;
        }
        if (target > 0 && target == excluded) {
            continue;
        }
        candidate[ANN_TARGET] = target;
        candidate[ANN_TARGET_INCARNATION] = incarnation;
        query.header[H_ERROR] = 0;
        query.header[H_MODE] = base_mode;
        int related = 0;
        if (validate_action_target(query, candidate, player, filter, related)) {
            return true;
        }
        error = query.header[H_ERROR];
        if ((error && error != ERR_COMMAND && error != ERR_STALE) ||
            (!error && query.header[H_MODE] != base_mode)) {
            uncertain_error = error;
            uncertain_mode = query.header[H_MODE];
        }
    }
    return false;
}

// Complete the unchosen target roles with native eligibility witnesses, then run
// the same entire announcement again. No intermediate witness chooses for a model.
// The only current cross-role rule is the maintained first/second distinct flag.
__device__ bool query_cast_target_completion(const ActionState &state, int *request, int player,
    const int *payments, int payment_capacity, const int *observations, bool staged,
    int frozen_roles, int selected_role, int selected_candidate, int &error, int &mode,
    int *invoice) {
    int header[HEADER_WORDS];
    for (int word = 0; word < HEADER_WORDS; ++word) {
        header[word] = state.header[word];
    }
    SourceInfoState information = *state.source_info;
    information.header = header;
    ActionState query = state;
    query.header = header;
    query.source_info = &information;
    int candidate[ANNOUNCEMENT_WORDS];
    for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
        candidate[word] = request[word];
    }
    if (invoice) {
        for (int word = 0; word < MANA_TYPE_COUNT + 3; ++word) {
            invoice[word] = 0;
        }
        invoice[0] = -1;
    }
    if (request[ANN_KIND] != ANN_KIND_CAST || (invoice && !staged) || frozen_roles < 0 ||
        frozen_roles >= 32 || selected_role < -1 || selected_role >= TARGET_ROLES) {
        error = ERR_COMMAND;
        mode = M_ERROR;
        return false;
    }
    CastTargetPrelude prelude = {};
    bool accepted = execute_announcement(query, candidate, player, payments, payment_capacity,
        observations, staged, false, invoice, nullptr, nullptr, &prelude);
    error = header[H_ERROR];
    mode = header[H_MODE];
    if (!prelude.reached) {
        if (accepted) {
            for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
                request[word] = candidate[word];
            }
        }
        return accepted;
    }
    if (state.header[H_STACK_COUNT] < 0 || state.header[H_STACK_COUNT] > QUEUE ||
        state.slots > POLICY_PHYSICAL_SLOTS) {
        if (invoice) {
            for (int word = 0; word < MANA_TYPE_COUNT + 3; ++word) {
                invoice[word] = 0;
            }
            invoice[0] = -1;
        }
        error = ERR_CAPACITY;
        mode = M_ERROR;
        return false;
    }
    if (selected_role >= 0) {
        if (invoice) {
            for (int word = 0; word < MANA_TYPE_COUNT + 3; ++word) {
                invoice[word] = 0;
            }
            invoice[0] = -1;
        }
        int target = 0, incarnation = 0;
        if (!cast_target_candidate(state, selected_candidate, target, incarnation, error)) {
            error = error ? error : ERR_COMMAND;
            mode = M_ERROR;
            return false;
        }
        candidate[announcement_target_word(selected_role, false)] = target;
        candidate[announcement_target_word(selected_role, true)] = incarnation;
        frozen_roles |= 1 << selected_role;
        for (int word = 0; word < HEADER_WORDS; ++word) {
            header[word] = state.header[word];
        }
        accepted = execute_announcement(query, candidate, player, payments, payment_capacity,
            observations, staged, false, invoice, nullptr, nullptr);
        error = header[H_ERROR];
        mode = header[H_MODE];
    }
    if (accepted) {
        for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
            request[word] = candidate[word];
        }
        return true;
    }
    header[H_ERROR] = 0;
    header[H_MODE] = state.header[H_MODE];
    int targets[TARGET_ROLES] = {}, incarnations[TARGET_ROLES] = {};
    int uncertain_error = 0, uncertain_mode = header[H_MODE];
    bool found = true;
    // If second is frozen, primary cannot borrow that same positive object.
    int excluded = prelude.distinct && (frozen_roles & 2) ? candidate[ANN_SECONDARY_TARGET] : 0;
    found = first_cast_target(query, candidate, player, prelude.filters[0], frozen_roles & 1,
        candidate[ANN_TARGET], candidate[ANN_TARGET_INCARNATION], excluded, targets[0],
        incarnations[0], uncertain_error, uncertain_mode);
    if (found) {
        header[H_ERROR] = 0;
        header[H_MODE] = state.header[H_MODE];
        found = first_cast_target(query, candidate, player, prelude.filters[1], frozen_roles & 2,
            candidate[ANN_SECONDARY_TARGET], candidate[ANN_SECONDARY_TARGET_INCARNATION],
            prelude.distinct ? targets[0] : 0, targets[1], incarnations[1], uncertain_error,
            uncertain_mode);
        if (!found && prelude.distinct && !(frozen_roles & 1)) {
            // A sole second-domain member may equal the first primary witness.
            // Reassign primary once, as a two-domain distinct matching problem.
            header[H_ERROR] = 0;
            header[H_MODE] = state.header[H_MODE];
            bool second =
                first_cast_target(query, candidate, player, prelude.filters[1], frozen_roles & 2,
                    candidate[ANN_SECONDARY_TARGET], candidate[ANN_SECONDARY_TARGET_INCARNATION], 0,
                    targets[1], incarnations[1], uncertain_error, uncertain_mode);
            header[H_ERROR] = 0;
            header[H_MODE] = state.header[H_MODE];
            found = second &&
                    first_cast_target(query, candidate, player, prelude.filters[0], false, 0, 0,
                        targets[1], targets[0], incarnations[0], uncertain_error, uncertain_mode);
        }
    }
    for (int role = 2; role < TARGET_ROLES && found; ++role) {
        header[H_ERROR] = 0;
        header[H_MODE] = state.header[H_MODE];
        found = first_cast_target(query, candidate, player, prelude.filters[role],
            frozen_roles & (1 << role), candidate[announcement_target_word(role, false)],
            candidate[announcement_target_word(role, true)], 0, targets[role], incarnations[role],
            uncertain_error, uncertain_mode);
    }
    if (!found) {
        if (uncertain_error || uncertain_mode != state.header[H_MODE]) {
            error = uncertain_error;
            mode = uncertain_mode;
        }
        return false;
    }
    for (int role = 0; role < TARGET_ROLES; ++role) {
        candidate[announcement_target_word(role, false)] = targets[role];
        candidate[announcement_target_word(role, true)] = incarnations[role];
    }
    for (int word = 0; word < HEADER_WORDS; ++word) {
        header[word] = state.header[word];
    }
    accepted = execute_announcement(query, candidate, player, payments, payment_capacity,
        observations, staged, false, invoice, nullptr, nullptr);
    error = header[H_ERROR];
    mode = header[H_MODE];
    if (accepted) {
        for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
            request[word] = candidate[word];
        }
    }
    return accepted;
}

// Admission-only independent hand-cost probe. This never certifies an action;
// query admission must still run the full native announcement with the selected
// candidate. The same validator owns disclosure, legendary/cardness and movement.
__device__ bool query_selected_discard_participant(const ActionState &state, int selected_discard,
    const int *request, int player, int &error, int &mode) {
    int header[HEADER_WORDS];
    for (int word = 0; word < HEADER_WORDS; ++word) {
        header[word] = state.header[word];
    }
    SourceInfoState information = *state.source_info;
    information.header = header;
    ActionState query = state;
    query.header = header;
    query.source_info = &information;
    DiscardPlan plan = {};
    bool accepted =
        validate_selected_discard_cost(query, selected_discard, request, player, 0, plan);
    error = header[H_ERROR];
    mode = header[H_MODE];
    return accepted;
}

// Read-only independent tap-cost probe. Range safety is checked here because
// admission has not yet run the complete payment preflight. Shape/current facts
// remain exclusively in the maintained participant validator.
__device__ bool query_selected_tap_participant(const ActionState &state, int source,
    const int *ability, int slot, int incarnation, const int *request, int player,
    const int *payments, int payment_capacity, int &error, int &mode) {
    int header[HEADER_WORDS];
    for (int word = 0; word < HEADER_WORDS; ++word) {
        header[word] = state.header[word];
    }
    ActionState query = state;
    query.header = header;
    int start = request[ANN_PLAN_START], count = request[ANN_PLAN_COUNT];
    bool accepted = false;
    if (start < 0 || start > payment_capacity || count < 0 || count > payment_capacity - start) {
        fail(header, ERR_CAPACITY);
    } else {
        accepted = validate_selected_tap_participant(
            query, source, ability, slot, incarnation, request, player, payments);
    }
    error = header[H_ERROR];
    mode = header[H_MODE];
    return accepted;
}

// Current source production after the same full activation preflight.
__device__ bool query_mana_activation(const ActionState &state, const int *request, int player,
    const int *payments, int payment_capacity, const int *observations, int &error, int &mode,
    int *facts) {
    facts[0] = -1;
    facts[1] = facts[2] = facts[3] = facts[4] = 0;
    if (request[ANN_KIND] != ANN_KIND_ACTIVATE) {
        error = ERR_COMMAND;
        mode = M_ERROR;
        return false;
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
    bool accepted = execute_announcement(query, request, player, payments, payment_capacity,
        observations, false, false, nullptr, facts, nullptr);
    error = header[H_ERROR];
    mode = header[H_MODE];
    if (accepted && facts[0] < 0) {
        error = ERR_COMMAND;
        mode = M_ERROR;
        return false;
    }
    return accepted;
}

// Explicit 601.2b-f inputs for an unlocked proposal. No payment/movement here.
// Cost choice and targets become immutable before mana abilities.
__device__ void select_announcement(
    const ActionState &state, const int *request, int player, int transaction) {
    int *header = state.header;
    if (header[H_MODE] != M_ANNOUNCEMENT || header[H_ANNOUNCEMENT_GENERIC] != -1 ||
        transaction != header[H_ANNOUNCEMENT_FRAME] || !header[H_STACK_COUNT]) {
        fail(header, ERR_COMMAND);
        return;
    }
    int *frame = state.stack + (header[H_STACK_COUNT] - 1) * FRAME_WORDS;
    int slot = frame[FR_SOURCE];
    if (frame[FR_INSTANCE] != transaction || player != frame[FR_CONTROLLER] ||
        request[ANN_KIND] != ANN_KIND_CAST || request[ANN_SLOT] != slot ||
        request[ANN_INCARNATION] != frame[FR_INCARNATION] ||
        !source_in_zone(state.objects, slot, frame[FR_INCARNATION], state.slots, Z_STACK)) {
        fail(header, ERR_STALE);
        return;
    }
    for (int word = ANN_ABILITY; word < ANNOUNCEMENT_WORDS; ++word) {
        if (word != ANN_TARGET && word != ANN_TARGET_INCARNATION && word != ANN_MANA_CHOICE &&
            word != ANN_COST_CHOICE && word != ANN_SACRIFICE_SLOT &&
            word != ANN_SACRIFICE_INCARNATION && word != ANN_REPLICATE_COUNT &&
            word != ANN_CHOSEN_X && word != ANN_TWO_BRID_COLORED && word != ANN_BASE_COST &&
            request[word]) {
            fail(header, ERR_COMMAND);
            return;
        }
    }
    const int *card = card_definition(state, state.objects[slot * OBJECT_WORDS + F_DEFINITION]);
    ManaCostView cost = card_mana_cost(card);
    int related = 0, departures = 0;
    int colored[MANA_TYPE_COUNT];
    int free_colored[MANA_TYPE_COUNT];
    if (!select_spell_base(
            state, card, request, player, frame[FR_CAST_ORIGIN] - 1, cost, free_colored) ||
        !select_two_brid_cost(header, request[ANN_BASE_COST] ? 0 : card[CARD_TWO_BRID],
            request[ANN_TWO_BRID_COLORED], cost, colored) ||
        !select_additional_spell_cost(state, card, request, cost) ||
        !validate_action_target(state, request, player, frame[FR_TARGET_FILTER], related) ||
        !total_spell_mana_cost(state, card, player, cost) ||
        !preflight_spell_sacrifice(state, card, request, player, nullptr, departures)) {
        return;
    }
    frame[FR_TARGET] = request[ANN_TARGET];
    frame[FR_TARGET_INCARNATION] = request[ANN_TARGET_INCARNATION];
    frame[FR_RELATED_STACK_INSTANCE] = related;
    frame[FR_REPLICATE_COUNT] = request[ANN_REPLICATE_COUNT];
    frame[FR_CHOSEN_X] = request[ANN_CHOSEN_X];
    state.stats[slot * STAT_WORDS + STAT_MANA_VALUE] =
        card[CARD_MANA_VALUE] + request[ANN_CHOSEN_X] * card[CARD_X_SYMBOLS];
    lock_announcement_cost(header, request, cost);
}

// CR602.2b uses the same locked-cost/payment service as an ordinary complete
// activation. The placed frame owns the independent ability lifetime, including
// after the source changes zones as a cost. Neither spell movement nor cast events apply.
// Shared completion admission. The query consumes exactly these maintained
// guards; no independent approximation of profile/lifetime/origin is kept.
__device__ ManaUseView locked_activation_use() {
    return {false, -1, -1};
}

__device__ const int *locked_activation_profile(
    const ActionState &state, const int *request, int player, const int *frame) {
    int *header = state.header;
    int index = header[H_ANNOUNCEMENT_ACTIVATION_PROFILE] - 1;
    if (index < 0 || index >= state.activation_count) {
        fail(header, ERR_STALE);
        return nullptr;
    }
    const int *ability = state.activations + index * ACTIVATION_WORDS;
    int slot = frame[FR_SOURCE];
    const int *object = state.objects + slot * OBJECT_WORDS;
    if (frame[FR_SPELL] || frame[FR_ABILITY_KIND] != STACK_ABILITY_KIND_ACTIVATED ||
        !staged_activation_supported(ability) ||
        ability[ACTIVATION_DEFINITION] != object[F_DEFINITION] ||
        ability[ACTIVATION_ABILITY] != frame[FR_ABILITY] ||
        ability[ACTIVATION_PROGRAM] != frame[FR_PROGRAM] ||
        !source_in_zone(
            state.objects, slot, frame[FR_INCARNATION], state.slots, ability[ACTIVATION_ZONE]) ||
        (ability[ACTIVATION_ZONE] == Z_BATTLEFIELD ? object[F_CONTROLLER] : object[F_OWNER]) !=
            player) {
        fail(header, ERR_STALE);
        return nullptr;
    }
    // Completion supplies only spending. Source/profile/targets and selected
    // sacrifice were frozen at BEGIN, before cost lock and mana abilities.
    // No source plan, convoke or new participant selection is admitted here.
    for (int word = ANN_ABILITY; word < ANNOUNCEMENT_WORDS; ++word) {
        if ((word >= ANN_WHITE && word < ANN_WHITE + MANA_TYPE_COUNT) || word == ANN_MANA_CHOICE ||
            word == ANN_RESTRICTED_START || word == ANN_RESTRICTED_COUNT) {
            continue;
        }
        if (request[word]) {
            fail(header, ERR_COMMAND);
            return nullptr;
        }
    }
    if (header[H_ANNOUNCEMENT_GENERIC] < 0) {
        fail(header, ERR_COMMAND);
        return nullptr;
    }
    return ability;
}

struct LockedActivationCompletion {
    const int *ability;
    int chosen[ANNOUNCEMENT_WORDS];
    DiscardPlan discard_plan;
};

__device__ void locked_activation_chosen(
    const ActionState &state, const int *request, const int *frame, int *chosen) {
    const int *header = state.header;
    for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
        chosen[word] = request[word];
    }
    chosen[ANN_ABILITY] = frame[FR_ABILITY];
    chosen[ANN_SACRIFICE_SLOT] = header[H_ANNOUNCEMENT_SACRIFICE_SLOT];
    chosen[ANN_SACRIFICE_INCARNATION] = header[H_ANNOUNCEMENT_SACRIFICE_INCARNATION];
    chosen[ANN_DISCARD_SLOT] = header[H_ANNOUNCEMENT_DISCARD_SLOT];
    chosen[ANN_DISCARD_INCARNATION] = header[H_ANNOUNCEMENT_DISCARD_INCARNATION];
}

__device__ bool preflight_locked_activation_participants(const ActionState &state,
    const int *ability, const int *chosen, int player, int slot, const int *payments,
    int &departures, DiscardPlan &discard_plan) {
    if (!validate_activation_tap_cost(state, slot, ability, chosen, player, payments) ||
        !validate_selected_sacrifice_cost(
            state, slot, ability, chosen, player, payments, departures) ||
        !validate_selected_graveyard_exile_cost(state, slot, ability, chosen, player, departures) ||
        !validate_source_move_cost(state, slot, ability, departures, -1) ||
        !validate_selected_discard_cost(state, ability[ACTIVATION_SELECTED_DISCARD], chosen, player,
            departures, discard_plan)) {
        return false;
    }
    return true;
}

__device__ bool preflight_locked_activation(const ActionState &state, const int *request,
    int player, int *frame, const int *payments, int capacity, LockedActivationCompletion &output) {
    int *header = state.header;
    const int *ability = locked_activation_profile(state, request, player, frame);
    if (!ability) {
        return false;
    }
    int slot = frame[FR_SOURCE];
    ManaCostView cost = {header[H_ANNOUNCEMENT_GENERIC], header + H_ANNOUNCEMENT_WHITE,
        header[H_ANNOUNCEMENT_HYBRID_MASK], header[H_ANNOUNCEMENT_HYBRID_COUNT]};
    int *chosen = output.chosen;
    locked_activation_chosen(state, request, frame, chosen);
    int events = 0, departures = 0;
    DiscardPlan &discard_plan = output.discard_plan;
    discard_plan = {};
    // Payment validates restricted mana as an activation, never as a spell.
    // A source tapped for mana during the announcement cannot also pay {T}.
    // Exhaust is a native per-ability/source-lifetime cost. Revalidate immediately
    // before the shared exactly-once commit, including independently staged imports.
    if (!validate_exhaust_activation(state, slot, ability) ||
        !validate_payment(state, request, player, payments, capacity, cost, events, &departures,
            locked_activation_use()) ||
        !preflight_locked_activation_participants(
            state, ability, chosen, player, slot, payments, departures, discard_plan)) {
        return false;
    }
    int target_events = frame[FR_TARGET_FILTER] && frame[FR_TARGET] > 0;
    if (events + 1 + target_events + ability[ACTIVATION_TAP_COST] +
            source_move_cost_events(ability) +
            (ability[ACTIVATION_SELECTED_SACRIFICE_TYPES] ? 2 : 0) +
            (ability[ACTIVATION_SELECTED_DISCARD] ? 2 : 0) +
            ability[ACTIVATION_SELECTED_OTHER_GRAVEYARD_CREATURE_EXILE] >
        EVENTS - header[H_EVENT_COUNT]) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    output.ability = ability;
    return true;
}

__device__ void complete_staged_activation(const ActionState &state, const int *request, int player,
    int *frame, const int *payments, int capacity) {
    LockedActivationCompletion completion;
    if (!preflight_locked_activation(
            state, request, player, frame, payments, capacity, completion)) {
        return;
    }
    int *header = state.header;
    int slot = frame[FR_SOURCE];
    const int *ability = completion.ability;
    const int *chosen = completion.chosen;
    const DiscardPlan &discard_plan = completion.discard_plan;
    commit_nonmana_activation(state, chosen, player, slot, ability, frame, payments, discard_plan);
    header[H_ANNOUNCEMENT_FRAME] = 0;
    header[H_ANNOUNCEMENT_ACTIVATION_PROFILE] = 0;
    // Include all real mana-activation/payment events before placing triggers.
    header[H_EVENT] = header[H_SCAN] = 0;
    header[H_MODE] = M_MATCH;
}

// Staged witness storage has an explicit transaction lifetime. No reveal occurs
// when choosing/locking it; CR601.2g mana abilities precede its601.2h payment.
__device__ void clear_announcement_behold(int *header) {
    header[H_ANNOUNCEMENT_BEHOLD_SLOT] = 0;
    header[H_ANNOUNCEMENT_BEHOLD_INCARNATION] = 0;
    header[H_ANNOUNCEMENT_BEHOLD_DEFINITION] = 0;
}

// Complete the already proposed lifetime. The locked total is not recomputed
// after mana activations. No partial 601.2h payment or second movement occurs.
// Exact common COMPLETE envelope, shared with read-only locked context.
__device__ int *locked_announcement_frame(
    const ActionState &state, const int *request, int player, int transaction) {
    int *header = state.header;
    if (header[H_MODE] != M_ANNOUNCEMENT || !transaction ||
        transaction != header[H_ANNOUNCEMENT_FRAME] || !header[H_STACK_COUNT]) {
        fail(header, ERR_COMMAND);
        return nullptr;
    }
    int *frame = state.stack + (header[H_STACK_COUNT] - 1) * FRAME_WORDS;
    int slot = frame[FR_SOURCE];
    if (frame[FR_INSTANCE] != transaction || player != frame[FR_CONTROLLER] ||
        request[ANN_KIND] != ANN_KIND_PAY_COST || request[ANN_SLOT] != slot ||
        request[ANN_INCARNATION] != frame[FR_INCARNATION] || slot <= 0 || slot >= state.slots ||
        state.objects[slot * OBJECT_WORDS + F_INCARNATION] != frame[FR_INCARNATION] ||
        (!header[H_ANNOUNCEMENT_ACTIVATION_PROFILE] &&
            state.objects[slot * OBJECT_WORDS + F_ZONE] != Z_STACK)) {
        fail(header, ERR_STALE);
        return nullptr;
    }
    return frame;
}

__device__ bool locked_spell_envelope(const ActionState &state, const int *request) {
    int *header = state.header;
    for (int word = ANN_TARGET; word < ANNOUNCEMENT_WORDS; ++word) {
        if (word != ANN_MANA_CHOICE && word != ANN_RESTRICTED_START &&
            word != ANN_RESTRICTED_COUNT && word != ANN_CONVOKE_START &&
            word != ANN_CONVOKE_COUNT && request[word]) {
            fail(header, ERR_COMMAND);
            return false;
        }
    }
    if (request[ANN_ABILITY] || request[ANN_PLAN_COUNT]) {
        fail(header, ERR_COMMAND);
        return false;
    }
    if (header[H_ANNOUNCEMENT_GENERIC] < 0) {
        fail(header, ERR_COMMAND);
        return false;
    }
    return true;
}

// The stack zone is not the spell's cast origin. Immutable selected printed
// types, not current STAT_TYPES, are the same input used by real completion.
__device__ ManaUseView locked_spell_use(const int *frame, const int *card) {
    return {true, frame[FR_CAST_ORIGIN] - 1, card[CARD_TYPES]};
}

struct LockedSpellCompletion {
    const int *card;
    int chosen[ANNOUNCEMENT_WORDS];
    DiscardPlan discard_plan;
};

__device__ bool preflight_locked_spell_participants(const ActionState &state, const int *card,
    const int *request, int player, const int *payments, int *chosen, int &events,
    DiscardPlan &discard_plan, int payment_departures) {
    const int *header = state.header;
    for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
        chosen[word] = request[word];
    }
    chosen[ANN_BEHOLD_SLOT] = header[H_ANNOUNCEMENT_BEHOLD_SLOT];
    chosen[ANN_BEHOLD_INCARNATION] = header[H_ANNOUNCEMENT_BEHOLD_INCARNATION];
    chosen[ANN_BEHOLD_DEFINITION] = header[H_ANNOUNCEMENT_BEHOLD_DEFINITION];
    chosen[ANN_COST_CHOICE] = header[H_ANNOUNCEMENT_COST_CHOICE];
    chosen[ANN_SACRIFICE_SLOT] = header[H_ANNOUNCEMENT_SACRIFICE_SLOT];
    chosen[ANN_SACRIFICE_INCARNATION] = header[H_ANNOUNCEMENT_SACRIFICE_INCARNATION];
    chosen[ANN_DISCARD_SLOT] = header[H_ANNOUNCEMENT_DISCARD_SLOT];
    chosen[ANN_DISCARD_INCARNATION] = header[H_ANNOUNCEMENT_DISCARD_INCARNATION];
    int selected_discard = chosen[ANN_DISCARD_SLOT] || chosen[ANN_DISCARD_INCARNATION]
                               ? card[CARD_FLASHBACK_SELECTED_DISCARD]
                               : 0;
    discard_plan = {};
    int departures = payment_departures;
    ManaCostView behold_cost = {};
    int behold_events = 0;
    if (!preflight_behold(state, card, chosen, player, behold_cost, behold_events) ||
        !behold_survives_mana_plan(state, chosen, payments) ||
        !preflight_spell_sacrifice(state, card, chosen, player, payments, departures) ||
        !validate_selected_discard_cost(
            state, selected_discard, chosen, player, departures, discard_plan)) {
        return false;
    }
    events += behold_events + (chosen[ANN_COST_CHOICE] == SPELL_COST_CHOICE_SACRIFICE ? 2 : 0) +
              (selected_discard ? 2 : 0);
    return true;
}

__device__ bool preflight_locked_spell(const ActionState &state, const int *request, int player,
    int *frame, const int *payments, int capacity, LockedSpellCompletion &output) {
    int *header = state.header;
    int slot = frame[FR_SOURCE];
    if (!locked_spell_envelope(state, request)) {
        return false;
    }
    if ((header[H_ANNOUNCEMENT_DISCARD_SLOT] || header[H_ANNOUNCEMENT_DISCARD_INCARNATION]) &&
        frame[FR_CAST_ORIGIN] != Z_GRAVEYARD + 1) {
        fail(header, ERR_COMMAND);
        return false;
    }
    ManaCostView cost = {header[H_ANNOUNCEMENT_GENERIC], header + H_ANNOUNCEMENT_WHITE,
        header[H_ANNOUNCEMENT_HYBRID_MASK], header[H_ANNOUNCEMENT_HYBRID_COUNT]};
    int events = 0, convoke_events = 0, payment_departures = 0;
    int payable_colored[MANA_TYPE_COUNT];
    ManaCostView payable_cost = cost;
    const int *card = card_definition(state, state.objects[slot * OBJECT_WORDS + F_DEFINITION]);
    if (!card ||
        !preflight_convoke(state, card, request, player, payments, capacity, cost, payable_cost,
            payable_colored, convoke_events) ||
        !payable_any_type(state, header[H_ANNOUNCEMENT_ANY_TYPE], payable_cost, payable_colored) ||
        !validate_payment(state, request, player, payments, capacity, payable_cost, events,
            &payment_departures, locked_spell_use(frame, card))) {
        return false;
    }
    events += convoke_events;
    int *chosen = output.chosen;
    if (!preflight_locked_spell_participants(state, card, request, player, payments, chosen, events,
            output.discard_plan, payment_departures)) {
        return false;
    }
    int target_events = 0;
    for (int role = 0; role < TARGET_ROLES; ++role) {
        target_events += frame[target_role_word(frame, role, FR_TARGET_FILTER)] &&
                         frame[target_role_word(frame, role, FR_TARGET)] > 0;
    }
    if (!card || events + 1 + target_events > EVENTS - header[H_EVENT_COUNT] ||
        (!(card[CARD_TYPES] & TYPE_CREATURE) && !can_record_noncreature_cast(header, player))) {
        if (header[H_MODE] != M_ERROR) {
            fail(header, card ? ERR_CAPACITY : ERR_PROGRAM);
        }
        return false;
    }
    output.card = card;
    return true;
}

__device__ void complete_announcement(const ActionState &state, const int *request, int player,
    int transaction, const int *payments, int capacity) {
    int *header = state.header;
    int *frame = locked_announcement_frame(state, request, player, transaction);
    if (!frame) {
        return;
    }
    int slot = frame[FR_SOURCE];
    if (header[H_ANNOUNCEMENT_ACTIVATION_PROFILE]) {
        complete_staged_activation(state, request, player, frame, payments, capacity);
        return;
    }
    LockedSpellCompletion completion;
    if (!preflight_locked_spell(state, request, player, frame, payments, capacity, completion)) {
        return;
    }
    const int *card = completion.card;
    const int *chosen = completion.chosen;
    commit_payment(state, request, player, payments, slot);
    commit_convoke(state, request, player, payments);
    commit_spell_sacrifice(state, card, chosen, player, frame[FR_INSTANCE]);
    commit_behold(state, chosen, player, frame[FR_INSTANCE]);
    if (chosen[ANN_DISCARD_SLOT]) {
        commit_selected_discard_cost(state, completion.discard_plan, player, frame[FR_INSTANCE]);
    }
    header[H_ANNOUNCEMENT_DISCARD_SLOT] = 0;
    header[H_ANNOUNCEMENT_DISCARD_INCARNATION] = 0;
    clear_announcement_behold(header);
    consume_prepared_permission(
        state, header[H_ANNOUNCEMENT_PREPARED_SOURCE], header[H_ANNOUNCEMENT_PREPARED_INCARNATION]);
    header[H_ANNOUNCEMENT_PREPARED_SOURCE] = 0;
    header[H_ANNOUNCEMENT_PREPARED_INCARNATION] = 0;
    publish_completed_cast(state, frame, card);
    finish_resolution_cast(state);
    header[H_ANNOUNCEMENT_FRAME] = 0;
    header[H_EVENT] = header[H_SCAN] = 0;
    header[H_MODE] = M_MATCH;
}

// Pure exact COMPLETE preflight. Share every consumer validator, including
// deferred Behold after mana, and never execute any payment/reveal/departure.
__device__ bool query_locked_completion(const ActionState &state, const int *request, int player,
    int transaction, const int *payments, int capacity, int &error, int &mode) {
    int header[HEADER_WORDS];
    for (int word = 0; word < HEADER_WORDS; ++word) {
        header[word] = state.header[word];
    }
    SourceInfoState information = *state.source_info;
    information.header = header;
    ActionState query = state;
    query.header = header;
    query.source_info = &information;
    int *frame = locked_announcement_frame(query, request, player, transaction);
    bool accepted = false;
    if (frame) {
        if (header[H_ANNOUNCEMENT_ACTIVATION_PROFILE]) {
            LockedActivationCompletion completion;
            accepted = preflight_locked_activation(
                query, request, player, frame, payments, capacity, completion);
        } else {
            LockedSpellCompletion completion;
            accepted = preflight_locked_spell(
                query, request, player, frame, payments, capacity, completion);
        }
    }
    error = header[H_ERROR];
    mode = header[H_MODE];
    return accepted;
}

// Cost-only compatibility in the ACTUAL locked window. No origin normalization,
// borrowed pre-BEGIN proof, payment affordability or future completion claim.
__device__ bool query_locked_route(const ActionState &state, const int *route, int player,
    int transaction, const int *payments, int capacity, const int *observations, int &error,
    int &mode) {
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
    if (header[H_MODE] != M_ANNOUNCEMENT || header[H_STACK_COUNT] <= 0 ||
        route[ANN_KIND] != ANN_KIND_ACTIVATE) {
        fail(header, ERR_COMMAND);
    } else {
        const int *top = state.stack + (header[H_STACK_COUNT] - 1) * FRAME_WORDS;
        int request[ANNOUNCEMENT_WORDS] = {};
        request[ANN_KIND] = ANN_KIND_PAY_COST;
        request[ANN_SLOT] = top[FR_SOURCE];
        request[ANN_INCARNATION] = top[FR_INCARNATION];
        request[ANN_MANA_CHOICE] = -1;
        int *frame = locked_announcement_frame(query, request, player, transaction);
        const int *ability = nullptr, *card = nullptr;
        if (frame) {
            if (header[H_ANNOUNCEMENT_ACTIVATION_PROFILE]) {
                ability = locked_activation_profile(query, request, player, frame);
            } else if (locked_spell_envelope(query, request)) {
                card = card_definition(
                    query, query.objects[frame[FR_SOURCE] * OBJECT_WORDS + F_DEFINITION]);
                if (!card) {
                    fail(header, ERR_UNKNOWN);
                }
            }
        }
        int facts[5], source_mode = header[H_MODE], source_error = 0;
        if ((ability || card) && query_mana_activation(query, route, player, payments, capacity,
                                     observations, source_error, source_mode, facts)) {
            ManaSourceActivation production;
            if (prepare_mana_source(query, route[ANN_SLOT], route[ANN_INCARNATION],
                    route[ANN_ABILITY], player, route[ANN_MANA_CHOICE], production)) {
                request[ANN_PLAN_COUNT] = 1;
                int payment[PAYMENT_SOURCE_WORDS] = {route[ANN_SLOT], route[ANN_INCARNATION],
                    route[ANN_ABILITY], route[ANN_MANA_CHOICE]};
                int chosen[ANNOUNCEMENT_WORDS], events = 0, departures = production.departure_facts;
                if (ability) {
                    DiscardPlan discard_plan = {};
                    locked_activation_chosen(query, request, frame, chosen);
                    accepted = validate_exhaust_activation(query, frame[FR_SOURCE], ability) &&
                               preflight_locked_activation_participants(query, ability, chosen,
                                   player, frame[FR_SOURCE], payment, departures, discard_plan);
                } else {
                    DiscardPlan discard_plan = {};
                    accepted = preflight_locked_spell_participants(query, card, request, player,
                        payment, chosen, events, discard_plan, production.departure_facts);
                }
            }
        } else if (source_error) {
            fail(header, source_error);
        }
    }
    error = header[H_ERROR];
    mode = header[H_MODE];
    return accepted;
}

// Exact locked context/available amounts, never a completion affordability test.
__device__ bool query_locked_mana_consumption(const ActionState &state, const int *request,
    int player, int transaction, int &error, int &mode, int *facts) {
    const int words = 7 + MANA_TYPE_COUNT + RESTRICTED_MANA_LOTS * (RESTRICTED_LOT_WORDS + 1);
    for (int word = 0; word < words; ++word) {
        facts[word] = -1;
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
    int *frame = locked_announcement_frame(query, request, player, transaction);
    bool accepted = false;
    if (frame) {
        if (header[H_ANNOUNCEMENT_ACTIVATION_PROFILE]) {
            const int *ability = locked_activation_profile(query, request, player, frame);
            if (ability) {
                accepted = capture_mana_consumption(query, player, locked_activation_use(), facts);
            }
        } else if (locked_spell_envelope(query, request)) {
            const int *card = card_definition(
                query, query.objects[frame[FR_SOURCE] * OBJECT_WORDS + F_DEFINITION]);
            if (!card) {
                fail(header, ERR_UNKNOWN);
            } else {
                accepted =
                    capture_mana_consumption(query, player, locked_spell_use(frame, card), facts);
            }
        }
    }
    if (!accepted) {
        for (int word = 0; word < words; ++word) {
            facts[word] = -1;
        }
    }
    error = header[H_ERROR];
    mode = header[H_MODE];
    return accepted;
}
