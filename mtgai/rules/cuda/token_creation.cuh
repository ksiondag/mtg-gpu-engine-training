__device__ void register_delayed_next_end(const ActionState &state, int source, int incarnation,
    int controller, int recipient, int recipient_incarnation, int program, int ability) {
    // Caller preflights one subscription before committing the creating operation.
    // CR603.7: source-independent; recipient identity follows only this lifetime.
    int *row = state.subscriptions + state.header[H_SUBSCRIPTION_COUNT]++ * SUB_WORDS;
    for (int word = 0; word < SUB_WORDS; ++word) {
        row[word] = 0;
    }
    row[SUB_SOURCE_BINDING] = BIND_DELAYED_NEXT_END;
    row[SUB_SOURCE] = source;
    row[SUB_INCARNATION] = incarnation;
    row[SUB_CONTROLLER] = controller;
    row[SUB_ABILITY] = ability;
    row[SUB_PROGRAM] = program;
    row[SUB_EVENT] = EV_PHASE_BEGAN;
    row[SUB_TURN_STEP] = STEP_END;
    row[SUB_ACTIVE] = row[SUB_ENABLED] = 1;
    row[SUB_STATIC_VALUE] = recipient;
    row[SUB_PREDICATE_VALUE] = recipient_incarnation;
}

// Creation replacement precedes entry evaluation, allocation and events.
// Only active in-game static subscriptions participate; no card-ID dispatch.
// Current admitted descriptors all replace artifact characteristics with the
// same nonartifact profile, so duplicate sources converge without a choice.
__device__ bool resolve_token_creation_definition(
    const ActionState &state, int controller, const int *&definition) {
    if (!definition || controller < 0 || controller >= PLAYER_COUNT) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    if (!(definition[CARD_TYPES] & TYPE_ARTIFACT)) {
        return true;
    }
    const int *replacement = nullptr;
    bool unknown = false;
    for (int index = 0; index < state.header[H_SUBSCRIPTION_COUNT]; ++index) {
        const int *rule = state.subscriptions + index * SUB_WORDS;
        if (rule[SUB_STATIC_RULE] != STATIC_CONTROLLER_TOKEN_CREATION_REPLACEMENT ||
            rule[SUB_ENABLED] == 0 || rule[SUB_ACTIVE] == 0) {
            continue;
        }
        int slot = rule[SUB_SOURCE];
        if (slot <= 0 || slot >= state.slots || rule[SUB_STATIC_VALUE] != TYPE_ARTIFACT) {
            fail(state.header, ERR_PROGRAM);
            return false;
        }
        const int *source = state.objects + slot * OBJECT_WORDS;
        if ((source[F_ZONE] >= 0 && source[F_ZONE] != Z_BATTLEFIELD) ||
            (source[F_INCARNATION] >= 0 && rule[SUB_INCARNATION] >= 0 &&
                source[F_INCARNATION] != rule[SUB_INCARNATION]) ||
            (source[F_DEFINITION] >= 0 && source[F_DEFINITION] != rule[SUB_DEFINITION]) ||
            (source[F_CONTROLLER] >= 0 && source[F_CONTROLLER] != controller) ||
            ability_loss_timestamp(state.source_info->effects, state.objects, state.subscriptions,
                state.header[H_SUBSCRIPTION_COUNT], slot, state.slots)) {
            continue;
        }
        if (source[F_ZONE] < 0 || source[F_INCARNATION] < 0 || rule[SUB_INCARNATION] < 0 ||
            source[F_DEFINITION] < 0 || source[F_CONTROLLER] < 0 || rule[SUB_ENABLED] < 0 ||
            rule[SUB_ACTIVE] < 0) {
            unknown = true;
            continue;
        }
        const int *candidate = card_definition(state, rule[SUB_PREDICATE_VALUE]);
        if (!candidate || !candidate[CARD_TOKEN] ||
            !ordinary_permanent_kind(candidate[CARD_KIND]) ||
            (candidate[CARD_TYPES] & TYPE_ARTIFACT) ||
            (replacement && replacement[CARD_DEFINITION] != candidate[CARD_DEFINITION])) {
            fail(state.header, ERR_PROGRAM);
            return false;
        }
        replacement = candidate;
    }
    if (!replacement && unknown) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    if (replacement) {
        definition = replacement;
    }
    return true;
}

// Named token profiles share permanent entry, ability binding and event groups.
// All allocations/entries are preflighted before any token or event is written.
__device__ bool create_tokens(const ActionState &state, int definition_id, int count,
    int controller, int instance, bool forced_tapped, int *effects, int keywords_until_end) {
    const int *definition = card_definition(state, definition_id);
    if (!definition || !definition[CARD_TOKEN] || !ordinary_permanent_kind(definition[CARD_KIND])) {
        fail(state.header, ERR_UNSUPPORTED);
        return false;
    }
    if (!resolve_token_creation_definition(state, controller, definition)) {
        return false;
    }
    definition_id = definition[CARD_DEFINITION];
    int tapped_on_entry = 0;
    int entry_counters = 0;
    if (!determine_entry_tapped(state, definition, controller, tapped_on_entry) ||
        !prepare_entry_counters(state, definition, controller, entry_counters)) {
        return false;
    }
    tapped_on_entry = tapped_on_entry || forced_tapped;
    if (count <= 0 || controller < 0 || controller >= PLAYER_COUNT) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    // The optional creation effect follows each actual produced incarnation.
    // Reserve all modifier storage before publishing or allocating any token.
    if (keywords_until_end < 0 || (keywords_until_end & ~KEYWORD_MASK) ||
        (keywords_until_end && !effects)) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    if (keywords_until_end) {
        int available = 0;
        for (int index = 0; index < EFFECTS; ++index) {
            available += !effects[index * EFFECT_WORDS + FX_ACTIVE];
        }
        if (count > available) {
            fail(state.header, ERR_CAPACITY);
            return false;
        }
    }
    int objects_per_token = 1 + (definition[CARD_ENTERS_PREPARED] != 0);
    int events_per_token =
        2 + (definition[CARD_ENTERS_PREPARED] != 0) +
        int(definition[CARD_KIND] == CARD_KIND_PLANESWALKER && definition[CARD_LOYALTY] > 0);
    if (count > EVENTS / events_per_token) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    // Preparation emits an event without a trace. A hand-behold witness emits
    // one reveal; counter replacements were resolved in the entry preflight.
    int behold_slot = state.header[H_CHOICE_SLOT];
    bool reveal = definition[CARD_ENTRY_POLICY] == ENTRY_POLICY_TAPPED_UNLESS_BEHOLD &&
                  state.header[H_CHOICE_ANSWER] > 0 && behold_slot > 0 &&
                  behold_slot < state.slots &&
                  state.objects[behold_slot * OBJECT_WORDS + F_ZONE] == Z_HAND;
    int traces_per_token = 3 + int(entry_counters > 0) + int(keywords_until_end > 0);
    if (state.tracing &&
        count * traces_per_token + int(reveal) > TRACES - state.header[H_TRACE_COUNT]) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    int free = 0, required_subscription_slots = 0;
    int needed_timestamps = keywords_until_end ? count : 0;
    for (int slot = 1; slot < state.slots && free < count * objects_per_token; ++slot) {
        if (vacant_object_slot(state, slot)) {
            ++free;
            int allocated_definition = free % objects_per_token == 0 && objects_per_token == 2
                                           ? definition[CARD_PREPARED_FACE]
                                           : definition_id;
            required_subscription_slots +=
                required_subscriptions(state, slot, allocated_definition);
            if ((free - 1) % objects_per_token == 0) {
                needed_timestamps += entry_timestamp_count(state, slot, definition);
            }
        }
    }
    if (free < count * objects_per_token ||
        required_subscription_slots > SUBSCRIPTIONS - state.header[H_SUBSCRIPTION_COUNT] ||
        !can_allocate_timestamps(state.header, needed_timestamps)) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    begin_turn_events(state.header, CONT_RESOLVE_EFFECT);
    int created = 0;
    for (int slot = 1; slot < state.slots && created < count; ++slot) {
        if (!vacant_object_slot(state, slot)) {
            continue;
        }
        int *obj = state.objects + slot * OBJECT_WORDS;
        int previous_incarnation = obj[F_INCARNATION];
        for (int field = 0; field < OBJECT_WORDS; ++field) {
            obj[field] = 0;
        }
        obj[F_INCARNATION] = previous_incarnation;
        obj[F_DEFINITION] = obj[F_PRINTED_DEFINITION] = definition_id;
        obj[F_OWNER] = obj[F_CONTROLLER] = controller;
        obj[F_CREATURE] = obj[F_PRINTED_CREATURE] = (definition[CARD_TYPES] & TYPE_CREATURE) != 0;
        obj[F_TOKEN] = 1;
        enter_permanent_in_group(state, slot, controller, definition,
            state.header[H_BOUNDARY_GROUP], instance, tapped_on_entry, entry_counters);
        if (keywords_until_end) {
            write_until_end_effect(state.header, effects, slot, obj[F_INCARNATION],
                FX_KIND_ADDITIVE, 0, 0, keywords_until_end);
            trace(state.header, state.logs, T_KEYWORDS, slot, obj[F_INCARNATION], instance,
                keywords_until_end, 0, state.header[H_BOUNDARY_GROUP], state.tracing);
        }
        turn_event(state.header, state.events, EV_TOKEN_CREATED, slot, obj[F_INCARNATION],
            controller, obj[F_CREATURE]);
        int *event = state.events + (state.header[H_EVENT_COUNT] - 1) * EVENT_WORDS;
        event[E_AMOUNT] = 1;
        trace(state.header, state.logs, T_TOKEN_CREATED, slot, obj[F_INCARNATION], instance,
            definition_id, controller, state.header[H_BOUNDARY_GROUP], state.tracing);
        ++created;
    }
    if (state.header[H_MODE] != M_ERROR) {
        state.header[H_MODE] = M_MATCH;
    }
    return state.header[H_MODE] != M_ERROR;
}

// CR707.2/707.9: definitions supply copiable values, while counters, tapping,
// damage and layer-6/7 modifiers stay with the original permanent. Intrinsic
// copy additions are retained as exact-lifetime subscriptions, not EOT effects.
// All recipient membership, allocation and entry replacements are prepared
// against the unchanged world before any copy enters (including self-targets).
__device__ bool create_token_copies(const ActionState &state, int player, int controller,
    int keywords, int program, int instance, int *effects) {
    int *header = state.header;
    if (player < 0 || player >= PLAYER_COUNT || controller < 0 || controller >= PLAYER_COUNT ||
        keywords < 0 || (keywords & ~KEYWORD_MASK)) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    const int *addition = nullptr;
    for (int index = 0; index < state.template_count; ++index) {
        const int *row = state.templates + index * SUB_WORDS;
        if (row[SUB_SOURCE_BINDING] == BIND_COPIABLE_ADDITION && row[SUB_PROGRAM] == program) {
            if (addition) {
                fail(header, ERR_PROGRAM);
                return false;
            }
            addition = row;
        }
    }
    if (!addition) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    PreparedPermanentEntry entries[EVENTS];
    int originals[EVENTS];
    int inherited[EVENTS];
    bool replaced[EVENTS];
    int count = 0;
    EntryReservations reservations = {};
    for (int source = 1; source < state.slots; ++source) {
        const int *object = state.objects + source * OBJECT_WORDS;
        if (object[F_ZONE] >= 0 && object[F_ZONE] != Z_BATTLEFIELD) {
            continue;
        }
        if (object[F_CONTROLLER] >= 0 && object[F_CONTROLLER] < PLAYER_COUNT &&
            object[F_CONTROLLER] != player) {
            continue;
        }
        const int *stat = state.stats + source * STAT_WORDS;
        int types = stat[STAT_INCARNATION] == object[F_INCARNATION] ? stat[STAT_TYPES] : -1;
        if (types >= 0 && !(types & TYPE_CREATURE)) {
            continue;
        }
        if (object[F_ZONE] != Z_BATTLEFIELD || object[F_CONTROLLER] != player ||
            object[F_CREATURE] != 1 || types < 0) {
            fail(header, ERR_UNKNOWN);
            return false;
        }
        const int *definition = card_definition(state, object[F_DEFINITION]);
        if (!definition) {
            fail(header, ERR_UNSUPPORTED);
            return false;
        }
        if (count >= EVENTS) {
            fail(header, ERR_CAPACITY);
            return false;
        }
        int original_definition = definition[CARD_DEFINITION];
        if (!resolve_token_creation_definition(state, controller, definition)) {
            return false;
        }
        replaced[count] = definition[CARD_DEFINITION] != original_definition;
        int slot = 0;
        for (int candidate = 1; candidate < state.slots; ++candidate) {
            if (!vacant_object_slot(state, candidate)) {
                continue;
            }
            bool reserved = false;
            for (const PreparedPermanentEntry *entry = reservations.head; entry;
                entry = entry->previous) {
                reserved |= entry->slot == candidate || entry->copy_slot == candidate;
            }
            if (!reserved) {
                slot = candidate;
                break;
            }
        }
        if (!slot) {
            fail(header, ERR_CAPACITY);
            return false;
        }
        int additions = int(!replaced[count]);
        for (int index = 0; index < header[H_SUBSCRIPTION_COUNT]; ++index) {
            const int *row = state.subscriptions + index * SUB_WORDS;
            additions += !replaced[count] && row[SUB_SOURCE_BINDING] == BIND_COPIABLE_ADDITION &&
                         row[SUB_SOURCE] == source &&
                         row[SUB_INCARNATION] == object[F_INCARNATION] &&
                         row[SUB_COPY_LAYER_TIMESTAMP] ==
                             copiable_layer_timestamp(effects, source, object[F_INCARNATION]);
        }
        if (!prepare_ordinary_entry(
                state, slot, controller, reservations, entries[count], nullptr, 0, 0, definition)) {
            return false;
        }
        if (entries[count].omitted) {
            clear_entry_transaction_scratch(state, entries[count].slot);
            reservations.head = entries[count].previous;
            continue;
        }
        if (entries[count].donor) {
            replaced[count] = true;
            additions = 0;
        }
        int time = replaced[count]
                       ? 0
                       : inherited_vanishing_counters(state, source, object[F_INCARNATION],
                             copiable_layer_timestamp(effects, source, object[F_INCARNATION]));
        if (time < 0 || entries[count].time_counters > 2147483647 - time) {
            if (header[H_MODE] != M_ERROR) {
                fail(header, ERR_CAPACITY);
            }
            return false;
        }
        entries[count].time_counters += time;
        reservations.traces += state.tracing && time > 0 && entries[count].time_counters == time;
        reservations.subscriptions += additions;
        reservations.timestamps += !replaced[count];
        reservations.events += 1;
        reservations.traces += state.tracing ? 1 : 0;
        originals[count] = source;
        inherited[count] = additions - int(!replaced[count]);
        ++count;
    }
    if (!count) {
        return true;
    }
    if (!validate_entry_reservations(state, reservations)) {
        return false;
    }
    // The subscription boundary is frozen too: copies cannot inherit the rows
    // just created for other members of the original cohort.
    int original_subscriptions = header[H_SUBSCRIPTION_COUNT];
    begin_turn_events(header, CONT_RESOLVE_EFFECT);
    for (int index = 0; index < count; ++index) {
        const PreparedPermanentEntry &entry = entries[index];
        commit_ordinary_entry(state, entry, header[H_BOUNDARY_GROUP], instance);
        if (entry.omitted) {
            continue;
        }
        int *object = state.objects + entry.slot * OBJECT_WORDS;
        int source = originals[index];
        int lifetime = state.objects[source * OBJECT_WORDS + F_INCARNATION];
        int timestamp = replaced[index] ? 0 : ++header[H_EFFECT_TIMESTAMP];
        int copied_keywords = replaced[index] ? 0 : keywords;
        int copied = 0;
        for (int subscription = 0; !replaced[index] && subscription <= original_subscriptions;
            ++subscription) {
            const int *descriptor = subscription == original_subscriptions
                                        ? addition
                                        : state.subscriptions + subscription * SUB_WORDS;
            bool added = subscription == original_subscriptions;
            if (!added &&
                (descriptor[SUB_SOURCE_BINDING] != BIND_COPIABLE_ADDITION ||
                    descriptor[SUB_SOURCE] != source || descriptor[SUB_INCARNATION] != lifetime ||
                    descriptor[SUB_COPY_LAYER_TIMESTAMP] !=
                        copiable_layer_timestamp(effects, source, lifetime))) {
                continue;
            }
            int *row = state.subscriptions + header[H_SUBSCRIPTION_COUNT]++ * SUB_WORDS;
            for (int word = 0; word < SUB_WORDS; ++word) {
                row[word] = descriptor[word];
            }
            row[SUB_SOURCE] = entry.slot;
            row[SUB_INCARNATION] = object[F_INCARNATION];
            row[SUB_CONTROLLER] = controller;
            row[SUB_DEFINITION] = object[F_DEFINITION];
            row[SUB_ENABLED] = row[SUB_ACTIVE] = 1;
            row[SUB_TIMESTAMP] = timestamp;
            row[SUB_COPY_LAYER_TIMESTAMP] = 0;
            row[SUB_GRANTED_KEYWORDS] = added ? keywords : descriptor[SUB_GRANTED_KEYWORDS];
            copied_keywords |= row[SUB_GRANTED_KEYWORDS];
            copied += !added;
        }
        if (copied != inherited[index]) {
            fail(header, ERR_PROGRAM);
            return false;
        }
        int *stat = state.stats + entry.slot * STAT_WORDS;
        stat[STAT_UNDERLYING_KEYWORDS] |= copied_keywords;
        stat[STAT_KEYWORDS] |= copied_keywords;
        turn_event(header, state.events, EV_TOKEN_CREATED, entry.slot, object[F_INCARNATION],
            controller, object[F_CREATURE]);
        state.events[(header[H_EVENT_COUNT] - 1) * EVENT_WORDS + E_AMOUNT] = 1;
        trace(header, state.logs, T_TOKEN_CREATED, entry.slot, object[F_INCARNATION], instance,
            object[F_DEFINITION], controller, header[H_BOUNDARY_GROUP], state.tracing);
    }
    return header[H_MODE] != M_ERROR && finish_permanent_entry_group(state, effects);
}

// CR 113.7a/608.2h/707.2: the source lifetime selects its current public
// copiable definition or the definition retained before departure. Intrinsic
// additions are immutable subscription descriptors keyed by that same lifetime;
// unlike printed rows they are never rebound by bind_source_abilities. Their
// active/enabled flags describe layer-6 ability loss, not copiable text.
// Existing rows remain allocated for the game, so no new persistent state or
// pointer into a reusable object slot is required for the departing descriptor.
__device__ bool create_source_token_copy(const ActionState &state, int source, int incarnation,
    int controller, int instance, int *effects, int extra_keywords, int delayed_program,
    int delayed_ability) {
    int *header = state.header;
    if (source <= 0 || source >= state.slots || incarnation <= 0 || controller < 0 ||
        controller >= PLAYER_COUNT) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    int definition_id = 0;
    if (!read_source_information(
            *state.source_info, source, incarnation, state.slots, F_DEFINITION, definition_id)) {
        return false;
    }
    const int *definition = card_definition(state, definition_id);
    if (!definition) {
        fail(header, ERR_UNSUPPORTED);
        return false;
    }
    int original_definition = definition_id;
    if (!resolve_token_creation_definition(state, controller, definition)) {
        return false;
    }
    definition_id = definition[CARD_DEFINITION];
    bool replaced = definition_id != original_definition;
    int slot = 0;
    for (int candidate = 1; candidate < state.slots; ++candidate) {
        if (vacant_object_slot(state, candidate)) {
            slot = candidate;
            break;
        }
    }
    if (!slot) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    int layer = 0;
    if (!read_source_information(*state.source_info, source, incarnation, state.slots,
            SOURCE_PROPERTY_COPY_LAYER, layer)) {
        return false;
    }
    if (extra_keywords < 0 || (extra_keywords & ~KEYWORD_MASK) ||
        ((delayed_program >= 0) != (delayed_ability > 0))) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    int original_subscriptions = header[H_SUBSCRIPTION_COUNT];
    int additions = 0;
    for (int index = 0; index < original_subscriptions; ++index) {
        const int *row = state.subscriptions + index * SUB_WORDS;
        additions += !replaced && row[SUB_SOURCE_BINDING] == BIND_COPIABLE_ADDITION &&
                     row[SUB_SOURCE] == source && row[SUB_INCARNATION] == incarnation &&
                     row[SUB_COPY_LAYER_TIMESTAMP] == layer;
    }
    PreparedPermanentEntry entry;
    EntryReservations reservations = {};
    if (!prepare_ordinary_entry(
            state, slot, controller, reservations, entry, nullptr, 0, 0, definition)) {
        return false;
    }
    if (entry.omitted) {
        clear_entry_transaction_scratch(state, entry.slot);
        return true;
    }
    if (entry.donor) {
        replaced = true;
        additions = 0;
    }
    int time = replaced ? 0 : inherited_vanishing_counters(state, source, incarnation, layer);
    if (time < 0 || entry.time_counters > 2147483647 - time) {
        if (header[H_MODE] != M_ERROR) {
            fail(header, ERR_CAPACITY);
        }
        return false;
    }
    entry.time_counters += time;
    reservations.traces += state.tracing && time > 0 && entry.time_counters == time;
    reservations.subscriptions +=
        additions + int(!replaced && extra_keywords != 0) + int(delayed_program >= 0);
    reservations.timestamps += additions != 0 || (!replaced && extra_keywords != 0);
    reservations.events += 1;
    reservations.traces += state.tracing ? 1 : 0;
    if (!validate_entry_reservations(state, reservations)) {
        return false;
    }
    begin_turn_events(header, CONT_RESOLVE_EFFECT);
    commit_ordinary_entry(state, entry, header[H_BOUNDARY_GROUP], instance);
    if (entry.omitted) {
        return true;
    }
    int *object = state.objects + slot * OBJECT_WORDS;
    int timestamp = additions || (!replaced && extra_keywords) ? ++header[H_EFFECT_TIMESTAMP] : 0;
    int keywords = replaced ? 0 : extra_keywords;
    for (int index = 0; !replaced && index < original_subscriptions; ++index) {
        const int *descriptor = state.subscriptions + index * SUB_WORDS;
        if (descriptor[SUB_SOURCE_BINDING] != BIND_COPIABLE_ADDITION ||
            descriptor[SUB_SOURCE] != source || descriptor[SUB_INCARNATION] != incarnation ||
            descriptor[SUB_COPY_LAYER_TIMESTAMP] != layer) {
            continue;
        }
        int *row = state.subscriptions + header[H_SUBSCRIPTION_COUNT]++ * SUB_WORDS;
        for (int word = 0; word < SUB_WORDS; ++word) {
            row[word] = descriptor[word];
        }
        row[SUB_SOURCE] = slot;
        row[SUB_INCARNATION] = object[F_INCARNATION];
        row[SUB_CONTROLLER] = controller;
        row[SUB_DEFINITION] = definition_id;
        row[SUB_ENABLED] = row[SUB_ACTIVE] = 1;
        row[SUB_TIMESTAMP] = timestamp;
        row[SUB_COPY_LAYER_TIMESTAMP] = 0;
        keywords |= row[SUB_GRANTED_KEYWORDS];
    }
    if (!replaced && extra_keywords) {
        int *row = state.subscriptions + header[H_SUBSCRIPTION_COUNT]++ * SUB_WORDS;
        for (int word = 0; word < SUB_WORDS; ++word) {
            row[word] = 0;
        }
        row[SUB_SOURCE_BINDING] = BIND_COPIABLE_ADDITION;
        row[SUB_SOURCE] = slot;
        row[SUB_INCARNATION] = object[F_INCARNATION];
        row[SUB_CONTROLLER] = controller;
        row[SUB_DEFINITION] = definition_id;
        row[SUB_SOURCE_ZONE] = Z_BATTLEFIELD;
        row[SUB_ACTIVE] = row[SUB_ENABLED] = 1;
        row[SUB_TIMESTAMP] = timestamp;
        row[SUB_GRANTED_KEYWORDS] = extra_keywords;
    }
    if (delayed_program >= 0) {
        register_delayed_next_end(state, source, incarnation, controller, slot,
            object[F_INCARNATION], delayed_program, delayed_ability);
    }
    int *stats = state.stats + slot * STAT_WORDS;
    stats[STAT_UNDERLYING_KEYWORDS] |= keywords;
    stats[STAT_KEYWORDS] |= keywords;
    turn_event(header, state.events, EV_TOKEN_CREATED, slot, object[F_INCARNATION], controller,
        object[F_CREATURE]);
    state.events[(header[H_EVENT_COUNT] - 1) * EVENT_WORDS + E_AMOUNT] = 1;
    trace(header, state.logs, T_TOKEN_CREATED, slot, object[F_INCARNATION], instance,
        object[F_DEFINITION], controller, header[H_BOUNDARY_GROUP], state.tracing);
    return header[H_MODE] != M_ERROR && finish_permanent_entry_group(state, effects);
}

// Copying changes only copiable characteristics. Physical identity, control,
// owner, token status, counters, damage, tap state and combat history remain.
__device__ bool apply_copiable_definition(const ActionState &state, int slot, int definition_id) {
    const int *definition = card_definition(state, definition_id);
    if (!definition) {
        fail(state.header, ERR_UNSUPPORTED);
        return false;
    }
    int *object = state.objects + slot * OBJECT_WORDS;
    object[F_DEFINITION] = definition_id;
    object[F_CREATURE] = (definition[CARD_TYPES] & TYPE_CREATURE) != 0;
    initialize_printed_characteristics(state, slot, definition);
    int *stat = state.stats + slot * STAT_WORDS;
    stat[STAT_KNOWN] = object[F_CREATURE] ? PT_KNOWLEDGE_BOTH : 0;
    int layer = copiable_layer_timestamp(state.effects, slot, object[F_INCARNATION]);
    for (int index = 0; index < state.header[H_SUBSCRIPTION_COUNT]; ++index) {
        const int *row = state.subscriptions + index * SUB_WORDS;
        if (row[SUB_SOURCE_BINDING] == BIND_COPIABLE_ADDITION && row[SUB_SOURCE] == slot &&
            row[SUB_INCARNATION] == object[F_INCARNATION] &&
            row[SUB_COPY_LAYER_TIMESTAMP] == layer) {
            stat[STAT_UNDERLYING_KEYWORDS] |= row[SUB_GRANTED_KEYWORDS];
        }
    }
    bind_source_abilities(state, slot);
    return state.header[H_MODE] != M_ERROR;
}

__device__ bool copy_permanent_until_end(
    const ActionState &state, int source, int incarnation, int target, int target_incarnation) {
    if (!live_source(state.objects, source, incarnation, state.slots)) {
        return true;
    }
    if (!live_source(state.objects, target, target_incarnation, state.slots)) {
        fail(state.header, ERR_STALE);
        return false;
    }
    int definition = state.objects[target * OBJECT_WORDS + F_DEFINITION];
    if (!card_definition(state, definition)) {
        fail(state.header, ERR_UNSUPPORTED);
        return false;
    }
    int layer = copiable_layer_timestamp(state.effects, target, target_incarnation);
    int original_subscriptions = state.header[H_SUBSCRIPTION_COUNT];
    int additions = 0;
    for (int index = 0; index < original_subscriptions; ++index) {
        const int *row = state.subscriptions + index * SUB_WORDS;
        additions += row[SUB_SOURCE_BINDING] == BIND_COPIABLE_ADDITION &&
                     row[SUB_SOURCE] == target && row[SUB_INCARNATION] == target_incarnation &&
                     row[SUB_COPY_LAYER_TIMESTAMP] == layer;
    }
    int free = -1;
    for (int index = 0; index < EFFECTS; ++index) {
        if (!state.effects[index * EFFECT_WORDS + FX_ACTIVE]) {
            free = index;
            break;
        }
    }
    if (free < 0 ||
        additions + required_subscriptions(state, source, definition) >
            SUBSCRIPTIONS - original_subscriptions ||
        !can_allocate_timestamps(state.header, 2)) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    int *object = state.objects + source * OBJECT_WORDS;
    int base = object[F_DEFINITION];
    for (int index = 0; index < EFFECTS; ++index) {
        const int *row = state.effects + index * EFFECT_WORDS;
        if (row[FX_ACTIVE] && row[FX_KIND] == FX_KIND_COPY_UNTIL_END && row[FX_TARGET] == source &&
            row[FX_INCARNATION] == incarnation) {
            base = row[FX_TOUGHNESS];
            break;
        }
    }
    int timestamp = ++state.header[H_EFFECT_TIMESTAMP];
    int *copy = state.effects + free * EFFECT_WORDS;
    copy[FX_ACTIVE] = 1;
    copy[FX_KIND] = FX_KIND_COPY_UNTIL_END;
    copy[FX_TARGET] = source;
    copy[FX_INCARNATION] = incarnation;
    copy[FX_POWER] = definition;
    copy[FX_TOUGHNESS] = base;
    // FX_KEYWORDS participates in the ordinary keyword layer. The original
    // creature flag is derivable from the base definition, so store no metadata
    // there that could accidentally grant an ability to an animated source.
    copy[FX_KEYWORDS] = 0;
    copy[FX_TURN] = state.header[H_TURN];
    copy[FX_TIMESTAMP] = timestamp;
    // Freeze membership before appending; self-copy cannot recursively copy rows.
    for (int index = 0; index < original_subscriptions; ++index) {
        const int *descriptor = state.subscriptions + index * SUB_WORDS;
        if (descriptor[SUB_SOURCE_BINDING] != BIND_COPIABLE_ADDITION ||
            descriptor[SUB_SOURCE] != target || descriptor[SUB_INCARNATION] != target_incarnation ||
            descriptor[SUB_COPY_LAYER_TIMESTAMP] != layer) {
            continue;
        }
        int *row = state.subscriptions + state.header[H_SUBSCRIPTION_COUNT]++ * SUB_WORDS;
        for (int word = 0; word < SUB_WORDS; ++word) {
            row[word] = descriptor[word];
        }
        row[SUB_SOURCE] = source;
        row[SUB_INCARNATION] = incarnation;
        row[SUB_DEFINITION] = definition;
        row[SUB_COPY_LAYER_TIMESTAMP] = timestamp;
        row[SUB_TIMESTAMP] = timestamp;
    }
    return apply_copiable_definition(state, source, definition);
}

// Cleanup expires the entire batch first. Restore the latest surviving layer
// or the original base only once per live permanent, before any SBA can run.
__device__ bool refresh_expired_copy_layers(const ActionState &state) {
    for (int slot = 1; slot < state.slots; ++slot) {
        int base = 0;
        for (int index = 0; index < EFFECTS; ++index) {
            const int *row = state.effects + index * EFFECT_WORDS;
            if (row[FX_ACTIVE] == 2 && row[FX_KIND] == FX_KIND_COPY_UNTIL_END &&
                row[FX_TARGET] == slot &&
                live_source(state.objects, slot, row[FX_INCARNATION], state.slots)) {
                base = row[FX_TOUGHNESS];
            }
        }
        if (!base) {
            continue;
        }
        int timestamp = 0;
        for (int index = 0; index < EFFECTS; ++index) {
            const int *row = state.effects + index * EFFECT_WORDS;
            if (row[FX_ACTIVE] == 1 && row[FX_KIND] == FX_KIND_COPY_UNTIL_END &&
                row[FX_TARGET] == slot &&
                row[FX_INCARNATION] == state.objects[slot * OBJECT_WORDS + F_INCARNATION] &&
                row[FX_TIMESTAMP] > timestamp) {
                base = row[FX_POWER];
                timestamp = row[FX_TIMESTAMP];
            }
        }
        if (required_subscriptions(state, slot, base) >
                SUBSCRIPTIONS - state.header[H_SUBSCRIPTION_COUNT] ||
            !can_allocate_timestamps(state.header, 1)) {
            fail(state.header, ERR_CAPACITY);
            return false;
        }
        if (!apply_copiable_definition(state, slot, base)) {
            return false;
        }
    }
    for (int index = 0; index < EFFECTS; ++index) {
        int *row = state.effects + index * EFFECT_WORDS;
        if (row[FX_ACTIVE] == 2 && row[FX_KIND] == FX_KIND_COPY_UNTIL_END) {
            row[FX_ACTIVE] = 0;
        }
    }
    return true;
}
