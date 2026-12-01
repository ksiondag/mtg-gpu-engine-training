// CR 722.3: preparation creates an alternative-characteristics copy in exile.
// This service has no card IDs and no decision-provider-specific behavior.
__device__ bool vacant_object_slot(const ActionState &state, int slot) {
    const int *object = state.objects + slot * OBJECT_WORDS;
    return object[F_ZONE] == Z_VOID && object[F_INCARNATION] >= 0 &&
           object[F_INCARNATION] < 2147483646;
}

__device__ int preparation_copy_slot(const ActionState &state, int source) {
    for (int slot = 1; slot < state.slots; ++slot) {
        if (slot != source && vacant_object_slot(state, slot)) {
            return slot;
        }
    }
    return 0;
}

__device__ bool validate_preparation(
    const ActionState &state, int source, const int *definition, bool entering) {
    int copy = preparation_copy_slot(state, source);
    const int *face = card_definition(state, definition[CARD_PREPARED_FACE]);
    if (!face || face[CARD_CAST_PROFILE] != CAST_PROFILE_PREPARED_ONLY) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    int needed = entering ? required_subscriptions(state, source, definition[CARD_DEFINITION]) : 0;
    if (copy) {
        needed += required_subscriptions(state, copy, face[CARD_DEFINITION]);
    }
    if (!copy || needed > SUBSCRIPTIONS - state.header[H_SUBSCRIPTION_COUNT]) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    return true;
}

__device__ bool validate_preparation_entry(
    const ActionState &state, int source, const int *definition) {
    return !definition[CARD_ENTERS_PREPARED] ||
           validate_preparation(state, source, definition, true);
}

// This primitive consumes a reserved slot and fixed descriptor. It never
// searches the mutated world for another free slot or face during commit.
__device__ void commit_reserved_card_copy(
    const ActionState &state, int slot, const int *face, int owner) {
    int *copy = state.objects + slot * OBJECT_WORDS;
    int incarnation = copy[F_INCARNATION] + 1;
    for (int field = 0; field < OBJECT_WORDS; ++field) {
        copy[field] = 0;
    }
    copy[F_DEFINITION] = copy[F_PRINTED_DEFINITION] = face[CARD_DEFINITION];
    copy[F_CREATURE] = copy[F_PRINTED_CREATURE] = (face[CARD_TYPES] & TYPE_CREATURE) != 0;
    copy[F_OWNER] = copy[F_CONTROLLER] = owner;
    copy[F_ZONE] = Z_EXILE;
    copy[F_SPELL_COPY] = COPY_KIND_CARD;
    copy[F_INCARNATION] = incarnation;
    // Created in exile, not moved there from another zone: no false exile event.
    int *stats = state.stats + slot * STAT_WORDS;
    for (int field = 0; field < STAT_WORDS; ++field) {
        stats[field] = 0;
    }
    stats[STAT_INCARNATION] = incarnation;
    stats[STAT_TYPES] = face[CARD_TYPES];
    stats[STAT_SUBTYPES] = face[CARD_SUBTYPES];
    stats[STAT_AURA] = int((face[CARD_SUBTYPES] & SUBTYPE_AURA) != 0);
    stats[STAT_CREATURE_TYPES_KNOWN] = 1;
    stats[STAT_PLANESWALKER_TYPES_KNOWN] = 1;
    for (int word = 0; word < PLANESWALKER_TYPE_ID_WORDS; ++word) {
        stats[STAT_PLANESWALKER_TYPES_0 + word] = face[CARD_PLANESWALKER_TYPES_0 + word];
    }
    for (int word = 0; word < CREATURE_TYPE_ID_WORDS; ++word) {
        stats[STAT_CREATURE_TYPES_0 + word] = face[CARD_CREATURE_TYPES_0 + word];
    }
    stats[STAT_MANA_VALUE] = face[CARD_MANA_VALUE];
    stats[STAT_CURRENT_COLORS] = -2;
    int *link = state.turn_objects + slot * TURN_OBJECT_WORDS;
    for (int field = 0; field < TURN_OBJECT_WORDS; ++field) {
        link[field] = -1;
    }
    link[TO_OUTSIDE_ELIGIBILITY_LIFETIME] = link[TO_CARD_PUBLIC_LIFETIME] = 0;
    link[TO_LIBRARY_LOWER_PLUS_ONE] = link[TO_LIBRARY_UPPER_PLUS_ONE] = 0;
    link[TO_PREPARATION_LIFETIME] = link[TO_PREPARATION_PARTNER] =
        link[TO_PREPARATION_PARTNER_LIFETIME] = 0;
    bind_source_abilities(state, slot);
}

__device__ void commit_reserved_preparation(
    const ActionState &state, int source, int slot, const int *face) {
    int *designation = state.turn_objects + source * TURN_OBJECT_WORDS;
    int *permanent = state.objects + source * OBJECT_WORDS;
    commit_reserved_card_copy(state, slot, face, permanent[F_CONTROLLER]);
    int incarnation = state.objects[slot * OBJECT_WORDS + F_INCARNATION];
    int *link = state.turn_objects + slot * TURN_OBJECT_WORDS;
    designation[TO_PREPARATION_LIFETIME] = permanent[F_INCARNATION];
    designation[TO_PREPARATION_PARTNER] = slot;
    designation[TO_PREPARATION_PARTNER_LIFETIME] = incarnation;
    link[TO_PREPARATION_LIFETIME] = incarnation;
    link[TO_PREPARATION_PARTNER] = source;
    link[TO_PREPARATION_PARTNER_LIFETIME] = permanent[F_INCARNATION];
    turn_event(state.header, state.events, EV_BECAME_PREPARED, source, permanent[F_INCARNATION],
        permanent[F_CONTROLLER], permanent[F_CREATURE]);
}

__device__ void commit_preparation(const ActionState &state, int source, const int *definition) {
    int slot = preparation_copy_slot(state, source);
    if (!slot || state.header[H_EVENT_COUNT] >= EVENTS) {
        fail(state.header, ERR_CAPACITY);
        return;
    }
    const int *face = card_definition(state, definition[CARD_PREPARED_FACE]);
    commit_reserved_preparation(state, source, slot, face);
}

__device__ void initialize_preparation(
    const ActionState &state, int source, const int *definition) {
    int *designation = state.turn_objects + source * TURN_OBJECT_WORDS;
    designation[TO_PREPARATION_LIFETIME] = 0;
    designation[TO_PREPARATION_PARTNER] = 0;
    designation[TO_PREPARATION_PARTNER_LIFETIME] = 0;
    if (definition[CARD_ENTERS_PREPARED]) {
        commit_preparation(state, source, definition);
    }
}

__device__ void consume_prepared_permission(const ActionState &state, int source, int incarnation) {
    if (source && state.objects[source * OBJECT_WORDS + F_ZONE] == Z_BATTLEFIELD &&
        state.objects[source * OBJECT_WORDS + F_INCARNATION] == incarnation) {
        state.turn_objects[source * TURN_OBJECT_WORDS + TO_PREPARATION_LIFETIME] = 0;
    }
}
