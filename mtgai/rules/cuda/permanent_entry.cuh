// Store occurrence information, never a later printed-face/type fallback.
__device__ void record_entry_types(const ActionState &state, int slot, int *event) {
    const int *obj = state.objects + slot * OBJECT_WORDS;
    const int *stats = state.stats + slot * STAT_WORDS;
    event[ZONE_EVENT_BASIC_LAND_TYPES] = stats[STAT_INCARNATION] == obj[F_INCARNATION] &&
                                                 stats[STAT_BASIC_LAND_TYPES] >= 0 &&
                                                 stats[STAT_BASIC_LAND_TYPES] <= 31
                                             ? stats[STAT_BASIC_LAND_TYPES] + 1
                                             : 0;
    event[E_ENTRY_PLAINS] = stats[STAT_INCARNATION] == obj[F_INCARNATION] &&
                                    stats[STAT_PLAINS] >= 0 && stats[STAT_PLAINS] <= 1
                                ? stats[STAT_PLAINS] + 1
                                : 0;
    event[E_ENTRY_TYPES] = stats[STAT_INCARNATION] == obj[F_INCARNATION] &&
                                   stats[STAT_TYPES] >= 0 && stats[STAT_TYPES] < 2147483647
                               ? stats[STAT_TYPES] + 1
                               : 0;
}

// Shared entry for admitted ordinary permanent cards. Callers determine source
// zone, controller and continuation; this service owns new-permanent state.
__device__ bool entry_permanent_kind(int kind) {
    return kind == CARD_KIND_LAND || ordinary_permanent_kind(kind);
}

// CR303.4f: this is attachment legality, not targeting. Neither controller
// relation nor hexproof/shroud restricts the currently admitted enchant-creature
// Auras. Protection needs its actual characteristic service when introduced.
__device__ int aura_entry_host(const ActionState &state, int aura, int host) {
    const int *definition = effective_entry_definition(state, aura);
    return definition ? enchant_host_legal(state.objects, state.stats, state.slots, aura, host,
                            definition[CARD_ENCHANT_FILTER])
                      : -2;
}

__device__ int entry_timestamp_count(const ActionState &state, int slot, const int *definition) {
    bool bind = required_subscriptions(state, slot, definition[CARD_DEFINITION]) > 0;
    for (int index = 0; index < state.header[H_SUBSCRIPTION_COUNT]; ++index) {
        const int *row = state.subscriptions + index * SUB_WORDS;
        bind |= row[SUB_SOURCE_BINDING] != BIND_COPIABLE_ADDITION && row[SUB_SOURCE] == slot;
    }
    return int(bind) + int(definition[CARD_ENCHANT_FILTER] != 0);
}

// Successful preparation writes only caller-owned plans/reservations. An
// unresolved color choice may use the existing request envelope; errors only
// publish their diagnostic. No objects, events, counters or subscriptions change.
__device__ bool prepare_ordinary_entry(const ActionState &state, int slot, int controller,
    EntryReservations &reservations, PreparedPermanentEntry &entry,
    const EntryAttachment *attachment, int additional_counters, int forced_tapped,
    const int *created_definition, int chosen_color) {
    int *header = state.header;
    if (slot <= 0 || slot >= state.slots || controller < 0 || controller >= PLAYER_COUNT) {
        fail(header, ERR_COMMAND);
        return false;
    }
    for (const PreparedPermanentEntry *prior = reservations.head; prior; prior = prior->previous) {
        if (prior == &entry || prior->slot == slot || prior->copy_slot == slot) {
            fail(header, ERR_COMMAND);
            return false;
        }
    }
    const int *obj = state.objects + slot * OBJECT_WORDS;
    const int *definition =
        created_definition ? created_definition : card_definition(state, obj[F_DEFINITION]);
    if (!definition || !entry_permanent_kind(definition[CARD_KIND])) {
        fail(header, ERR_UNSUPPORTED);
        return false;
    }
    if ((!created_definition &&
            (obj[F_CREATURE] != int((definition[CARD_TYPES] & TYPE_CREATURE) != 0) ||
                obj[F_TOKEN] != 0 || obj[F_ZONE] < 0)) ||
        obj[F_INCARNATION] < 0) {
        fail(header, ERR_UNKNOWN);
        return false;
    }
    if (created_definition ? !vacant_object_slot(state, slot)
                           : (obj[F_ZONE] == Z_BATTLEFIELD || obj[F_ZONE] == Z_VOID)) {
        fail(header, ERR_COMMAND);
        return false;
    }
    if (obj[F_INCARNATION] >= 2147483646) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    PreparedPermanentEntry plan = {};
    plan.previous = reservations.head;
    plan.physical_definition = definition[CARD_DEFINITION];
    if (!prepare_entry_copy(state, slot, controller, definition, plan)) {
        return false;
    }
    plan.definition = definition;
    plan.slot = slot;
    plan.controller = controller;
    plan.incarnation = obj[F_INCARNATION];
    plan.source_zone = obj[F_ZONE];
    plan.color = -2;
    if (!prepare_effective_entry_attachment(state, plan, attachment)) {
        return false;
    }
    if (plan.omitted) {
        entry = plan;
        reservations.head = &entry;
        return true;
    }
    if (!prepare_entry_behold(state, slot, definition, controller)) {
        return false;
    }
    if (forced_tapped == 1) {
        plan.tapped = 1;
    } else if (forced_tapped != 0 ||
               !determine_entry_tapped(state, definition, controller, plan.tapped)) {
        return false;
    }
    if (!prepare_entry_counters(
            state, definition, controller, plan.counters, additional_counters)) {
        return false;
    }
    int needed =
        required_subscriptions(state, slot, definition[CARD_DEFINITION]) + plan.inherited_count;
    for (int index = 0; index < state.template_count; ++index) {
        const int *row = state.templates + index * SUB_WORDS;
        if (row[SUB_DEFINITION] == definition[CARD_DEFINITION] &&
            row[SUB_SOURCE_BINDING] == BIND_PRINTED && row[SUB_EVENT] == EV_LAST_TIME_REMOVED) {
            if (plan.time_counters > 2147483647 - row[SUB_PREDICATE_VALUE]) {
                fail(header, ERR_CAPACITY);
                return false;
            }
            plan.time_counters += row[SUB_PREDICATE_VALUE];
        }
        needed += plan.vanishing_ability && row[SUB_ABILITY] == plan.vanishing_ability &&
                  row[SUB_SOURCE_BINDING] == BIND_COPIABLE_ADDITION &&
                  row[SUB_DEFINITION] == plan.physical_definition;
    }
    int events =
        1 +
        int(definition[CARD_ENTRY_POLICY] == ENTRY_POLICY_TAPPED_UNLESS_BEHOLD &&
            header[H_CHOICE_ANSWER] &&
            state.objects[header[H_CHOICE_SLOT] * OBJECT_WORDS + F_ZONE] == Z_HAND) +
        int(definition[CARD_ENTERS_PREPARED] != 0) +
        int(definition[CARD_KIND] == CARD_KIND_PLANESWALKER && definition[CARD_LOYALTY] > 0);
    if (definition[CARD_ENTERS_PREPARED]) {
        plan.prepared_face = card_definition(state, definition[CARD_PREPARED_FACE]);
        if (!plan.prepared_face ||
            plan.prepared_face[CARD_CAST_PROFILE] != CAST_PROFILE_PREPARED_ONLY) {
            fail(header, ERR_PROGRAM);
            return false;
        }
        for (int copy = 1; copy < state.slots; ++copy) {
            if (copy == slot || !vacant_object_slot(state, copy)) {
                continue;
            }
            bool reserved = false;
            for (const PreparedPermanentEntry *prior = reservations.head; prior;
                prior = prior->previous) {
                reserved |= prior->copy_slot == copy || prior->slot == copy;
            }
            if (!reserved) {
                plan.copy_slot = copy;
                plan.copy_incarnation = state.objects[copy * OBJECT_WORDS + F_INCARNATION];
                break;
            }
        }
        if (!plan.copy_slot) {
            fail(header, ERR_CAPACITY);
            return false;
        }
        needed +=
            required_subscriptions(state, plan.copy_slot, plan.prepared_face[CARD_DEFINITION]);
    }
    int timestamps = entry_timestamp_count(state, slot, definition) +
                     int(plan.inherited_count > 0 || plan.vanishing_ability > 0);
    // Movement + entry, a positive counter trace, and the existing Aura
    // caller's attachment trace. Preparation emits an event but no trace.
    int traces = state.tracing ? 2 + int(plan.counters > 0) + int(plan.time_counters > 0) +
                                     int(definition[CARD_ENCHANT_FILTER] != 0)
                               : 0;
    if (obj[F_INCARNATION] >= 2147483646 ||
        needed > SUBSCRIPTIONS - header[H_SUBSCRIPTION_COUNT] - reservations.subscriptions ||
        events > EVENTS - reservations.events ||
        traces > TRACES - header[H_TRACE_COUNT] - reservations.traces ||
        !can_allocate_timestamps(header, reservations.timestamps + timestamps)) {
        if (header[H_MODE] != M_ERROR) {
            fail(header, ERR_CAPACITY);
        }
        return false;
    }
    if (chosen_color != -3) {
        if (!definition[CARD_ENTRY_COLOR_CHOICE] || chosen_color < 0 || chosen_color >= 5) {
            fail(header, ERR_STALE);
            return false;
        }
        plan.color = chosen_color;
    } else {
        if (!prepare_entry_color(state, slot, definition, controller)) {
            return false;
        }
        if (definition[CARD_ENTRY_COLOR_CHOICE]) {
            plan.color = header[H_CHOICE_ANSWER];
        }
    }
    entry = plan;
    reservations.head = &entry;
    reservations.subscriptions += needed;
    reservations.timestamps += timestamps;
    reservations.events += events;
    reservations.traces += traces;
    return true;
}

// Revalidate every reserved lifetime before the first public move. This
// checks identity/capacity only; replacement decisions remain frozen in plans.
__device__ bool validate_entry_reservations(
    const ActionState &state, const EntryReservations &reservations) {
    for (const PreparedPermanentEntry *entry = reservations.head; entry; entry = entry->previous) {
        const int *object = state.objects + entry->slot * OBJECT_WORDS;
        if (!validate_final_entry_copy(state, *entry)) {
            return false;
        }
        if (object[F_ZONE] != entry->source_zone || object[F_INCARNATION] != entry->incarnation ||
            (entry->source_zone != Z_VOID && object[F_DEFINITION] != entry->physical_definition)) {
            fail(state.header, ERR_STALE);
            return false;
        }
        if (entry->donor &&
            (!live_source(state.objects, entry->donor, entry->donor_incarnation, state.slots) ||
                copiable_layer_timestamp(state.effects, entry->donor, entry->donor_incarnation) !=
                    entry->donor_layer)) {
            fail(state.header, ERR_STALE);
            return false;
        }
        if (entry->copy_slot &&
            (!vacant_object_slot(state, entry->copy_slot) ||
                state.objects[entry->copy_slot * OBJECT_WORDS + F_INCARNATION] !=
                    entry->copy_incarnation)) {
            fail(state.header, ERR_STALE);
            return false;
        }
        if (entry->attachment.slot &&
            (!live_source(state.objects, entry->attachment.slot, entry->attachment.incarnation,
                 state.slots) ||
                enchant_host_legal(state.objects, state.stats, state.slots, entry->slot,
                    entry->attachment.slot, entry->definition[CARD_ENCHANT_FILTER]) != 1)) {
            fail(state.header, ERR_STALE);
            return false;
        }
    }
    if (reservations.subscriptions > SUBSCRIPTIONS - state.header[H_SUBSCRIPTION_COUNT] ||
        reservations.events > EVENTS ||
        reservations.traces > TRACES - state.header[H_TRACE_COUNT] ||
        !can_allocate_timestamps(state.header, reservations.timestamps)) {
        if (state.header[H_MODE] != M_ERROR) {
            fail(state.header, ERR_CAPACITY);
        }
        return false;
    }
    return true;
}

// The caller validates all prepared lifetimes before beginning a multi-entry
// commit. No replacement policy or copy-slot allocation is queried here.
__device__ void commit_ordinary_entry(const ActionState &state, const PreparedPermanentEntry &entry,
    int group, int instance, int finality_counters) {
    if (entry.omitted) {
        clear_entry_transaction_scratch(state, entry.slot);
        return;
    }
    if (entry.source_zone == Z_VOID) {
        int *object = state.objects + entry.slot * OBJECT_WORDS;
        int incarnation = object[F_INCARNATION];
        for (int word = 0; word < OBJECT_WORDS; ++word) {
            object[word] = 0;
        }
        object[F_INCARNATION] = incarnation;
        object[F_DEFINITION] = object[F_PRINTED_DEFINITION] = entry.physical_definition;
        object[F_CREATURE] = object[F_PRINTED_CREATURE] =
            (entry.definition[CARD_TYPES] & TYPE_CREATURE) != 0;
        object[F_TOKEN] = 1;
        object[F_OWNER] = object[F_CONTROLLER] = entry.controller;
    }
    enter_permanent_in_group(state, entry.slot, entry.controller, entry.definition, group, instance,
        entry.tapped, entry.counters, finality_counters, entry.copy_slot, entry.prepared_face,
        entry.color);
    commit_entry_copy(state, entry);
    if (state.header[H_MODE] != M_ERROR && entry.attachment.slot) {
        int *aura = state.objects + entry.slot * OBJECT_WORDS;
        aura[F_ATTACHED] = entry.attachment.slot;
        aura[F_ATTACHED_INCARNATION] = entry.attachment.incarnation;
        int timestamp = ++state.header[H_EFFECT_TIMESTAMP];
        state.turn_objects[entry.slot * TURN_OBJECT_WORDS + TO_ATTACHMENT_TIMESTAMP] = timestamp;
        for (int index = 0; index < state.header[H_SUBSCRIPTION_COUNT]; ++index) {
            int *rule = state.subscriptions + index * SUB_WORDS;
            if (rule[SUB_SOURCE] == entry.slot) {
                rule[SUB_TIMESTAMP] = timestamp;
            }
        }
        trace(state.header, state.logs, T_ATTACHMENT, entry.slot, aura[F_INCARNATION], instance,
            entry.attachment.slot, entry.attachment.incarnation, group, state.tracing);
    }
}

__device__ const int *prepare_permanent_entry(
    const ActionState &state, int slot, int controller, int &tapped_on_entry) {
    // Suspended zone-duration storage still carries its own frozen facts.
    // Reuse ordinary validation without retaining a stack-local reservation.
    EntryReservations reservations = {};
    PreparedPermanentEntry entry;
    if (!prepare_ordinary_entry(state, slot, controller, reservations, entry)) {
        return nullptr;
    }
    tapped_on_entry = entry.tapped;
    return entry.definition;
}

__device__ void enter_permanent_in_group(const ActionState &state, int slot, int controller,
    const int *definition, int group, int instance, int tapped_on_entry, int entry_counter_amount,
    int finality_counters, int copy_slot, const int *prepared_face, int chosen_color) {
    // CR400.7d preserves the spell's actual caster, including a stolen spell.
    // Imported stack history remains unknown; nonstack entry is explicitly uncast.
    int *history = state.turn_objects + slot * TURN_OBJECT_WORDS;
    const int *before = state.objects + slot * OBJECT_WORDS;
    int caster = before[F_ZONE] != Z_STACK || before[F_SPELL_COPY] == COPY_KIND_SPELL ? 0
                 : history[TO_CAST_LIFETIME] == before[F_INCARNATION] ? history[TO_CAST_PLAYER]
                                                                      : -1;
    commit_entry_behold(state, slot, definition, controller, instance);
    move_object(state.header, state.objects, state.events, slot, Z_BATTLEFIELD, group, state.logs,
        state.tracing, nullptr, false, tapped_on_entry);
    int *obj = state.objects + slot * OBJECT_WORDS;
    obj[F_CONTROLLER] = controller;
    obj[F_DEFINITION] = definition[CARD_DEFINITION];
    obj[F_CREATURE] = (definition[CARD_TYPES] & TYPE_CREATURE) != 0;
    history[TO_CAST_LIFETIME] = obj[F_INCARNATION];
    history[TO_CAST_PLAYER] = caster;
    int *event = state.events + (state.header[H_EVENT_COUNT] - 1) * EVENT_WORDS;
    event[E_CONTROLLER] = controller;
    event[E_CREATURE] = obj[F_CREATURE];
    event[E_TURN_STEP] = state.header[H_TURN_STEP];
    event[E_TURN] = state.header[H_TURN];
    // The new lifetime receives its entry counters before occurrence matching/SBAs.
    obj[F_FINALITY_COUNTERS] = finality_counters;
    initialize_prepared_permanent(
        state, slot, definition, entry_counter_amount, copy_slot, prepared_face, chosen_color);
    if (definition[CARD_KIND] == CARD_KIND_PLANESWALKER && obj[F_LOYALTY] > 0) {
        int *placement = state.events + state.header[H_EVENT_COUNT]++ * EVENT_WORDS;
        loyalty_change_event(
            placement, state.header, state.objects, slot, obj[F_LOYALTY], controller);
        placement[E_GROUP] = group;
    }
    record_entry_types(state, slot, event);
    trace(state.header, state.logs, T_ENTER, slot, obj[F_INCARNATION], instance, obj[F_DEFINITION],
        controller, group, state.tracing);
    if (state.header[H_MODE] != M_ERROR) {
        state.header[H_MODE] = M_MATCH;
    }
}

// Validate unsupported group families before any ordinary preparation can open
// a choice envelope. Aura attachment answers are explicit, never guessed.
__device__ bool prepare_ordinary_entry_group(const ActionState &state, const int *slots,
    const int *controllers, int count, PreparedPermanentEntry *entries, int capacity,
    EntryReservations &reservations, const EntryAttachment *attachments) {
    if (count < 0 || count > EVENTS || count > capacity ||
        (count && (!slots || !controllers || !entries)) || reservations.head ||
        reservations.subscriptions || reservations.timestamps || reservations.events ||
        reservations.traces) {
        fail(state.header, ERR_COMMAND);
        return false;
    }
    for (int index = 0; index < count; ++index) {
        int slot = slots[index];
        if (slot <= 0 || slot >= state.slots) {
            fail(state.header, ERR_COMMAND);
            return false;
        }
        const int *object = state.objects + slot * OBJECT_WORDS;
        const int *definition = card_definition(state, object[F_DEFINITION]);
        if (!definition || (definition[CARD_ENCHANT_FILTER] && !attachments) ||
            definition[CARD_ENTRY_COLOR_CHOICE] ||
            definition[CARD_ENTRY_POLICY] == ENTRY_POLICY_TAPPED_UNLESS_BEHOLD ||
            definition[CARD_TOKEN] || object[F_SPELL_COPY] > 0) {
            fail(state.header, ERR_UNSUPPORTED);
            return false;
        }
        if (definition[CARD_ENCHANT_FILTER] && attachments[index].slot <= 0) {
            fail(state.header, ERR_COMMAND);
            return false;
        }
        if (object[F_OWNER] < 0 || object[F_OWNER] >= PLAYER_COUNT || object[F_SPELL_COPY] < 0) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
        for (int earlier = 0; earlier < index; ++earlier) {
            if (slots[earlier] == slot) {
                fail(state.header, ERR_COMMAND);
                return false;
            }
        }
    }
    for (int index = 0; index < count; ++index) {
        if (!prepare_ordinary_entry(state, slots[index], controllers[index], reservations,
                entries[index], attachments ? attachments + index : nullptr)) {
            return false;
        }
    }
    return validate_entry_reservations(state, reservations);
}

// One device call installs the entire group before the executor can match any
// occurrence. Direct entry resources and lifetimes are checked before movement;
// later characteristic/matcher failures are not a universal rollback guarantee.
__device__ bool commit_ordinary_entry_group(const ActionState &state, int *effects,
    const PreparedPermanentEntry *entries, int count, const EntryReservations &reservations,
    int instance, int continuation) {
    int *header = state.header;
    if (count < 0 || count > EVENTS || (count && (!entries || !effects)) || instance < 0 ||
        (continuation != CONT_RESOLVE_EFFECT && continuation != CONT_PLACE_TRIGGERS)) {
        fail(header, ERR_COMMAND);
        return false;
    }
    if (reservations.head != (count ? entries + count - 1 : nullptr)) {
        fail(header, ERR_COMMAND);
        return false;
    }
    for (int index = 0; index < count; ++index) {
        if (entries[index].previous != (index ? entries + index - 1 : nullptr)) {
            fail(header, ERR_COMMAND);
            return false;
        }
    }
    if (!validate_entry_reservations(state, reservations)) {
        return false;
    }
    bool entering = false;
    for (int index = 0; index < count; ++index) {
        entering |= !entries[index].omitted;
    }
    if (!entering) {
        for (int index = 0; index < count; ++index) {
            clear_entry_transaction_scratch(state, entries[index].slot);
        }
        return true;
    }
    if (header[H_BOUNDARY_GROUP] == 2147483647) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    begin_turn_events(header, continuation);
    const int group = ++header[H_BOUNDARY_GROUP];
    for (int index = 0; index < count; ++index) {
        commit_ordinary_entry(state, entries[index], group, instance);
        if (header[H_MODE] == M_ERROR) {
            return false;
        }
    }
    return finish_permanent_entry_group(state, effects);
}

// Entry producers share one completed-world refresh before matching any ETB.
__device__ bool finish_permanent_entry_group(const ActionState &state, int *effects) {
    int *header = state.header;
    for (int index = 0; index < header[H_EVENT_COUNT]; ++index) {
        const int *event = state.events + index * EVENT_WORDS;
        if (event[E_KIND] == EV_ZONE_CHANGED && event[E_TO_ZONE] == Z_BATTLEFIELD) {
            bind_source_abilities(state, event[E_SUBJECT]);
        }
    }
    if (!recalculate_stats(header, state.objects, state.stats, effects, state.slots,
            state.subscriptions, false,
            {state.definitions, state.definition_count, state.colors, state.search_definitions,
                state.search_definition_count})) {
        return false;
    }
    for (int index = 0; index < header[H_EVENT_COUNT]; ++index) {
        int *event = state.events + index * EVENT_WORDS;
        if (event[E_KIND] == EV_ZONE_CHANGED && event[E_TO_ZONE] == Z_BATTLEFIELD) {
            record_entry_types(state, event[E_SUBJECT], event);
        }
    }
    header[H_MODE] = M_MATCH;
    return true;
}
