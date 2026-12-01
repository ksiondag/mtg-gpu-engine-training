// This private consumer reads world damage history; unrelated PT/threshold
// services retain the original shared ContinuousRulesView and interface.
__device__ int current_keyword_mask(const int *stats, const int *effects, int slot, int incarnation,
    const ContinuousRulesView &view, const int *noncombat_damage_received);

// Per-game source facts; properties are keyed by physical slot AND lifetime.
// Program masks are compiler data. Decisions never supply LKI values.

__device__ unsigned long long source_program_fields(const SourceInfoState &state, int program) {
    if (program < 0 || program >= state.program_count) {
        fail(state.header, ERR_PROGRAM);
        return 0;
    }
    const int *row = state.requirements + program * SOURCE_REQUIREMENT_WORDS;
    return ((unsigned int)row[0] | ((unsigned long long)(unsigned int)row[1] << 32)) &
           ~((1ULL << SOURCE_PROPERTY_ENTRY_SUBJECT_MOUNTAIN) |
               (1ULL << SOURCE_PROPERTY_ENTRY_SUBJECT_POWER) |
               (1ULL << SOURCE_PROPERTY_EVENT_SUBJECT_CONTROLLER) |
               (1ULL << SOURCE_PROPERTY_EVENT_SUBJECT_DAMAGE));
}

__device__ unsigned long long entry_subject_fields(const SourceInfoState &state, int program) {
    if (program < 0 || program >= state.program_count) {
        return 0;
    }
    const int *row = state.requirements + program * SOURCE_REQUIREMENT_WORDS;
    return (((unsigned int)row[0] | ((unsigned long long)(unsigned int)row[1] << 32)) &
            ((1ULL << SOURCE_PROPERTY_ENTRY_SUBJECT_MOUNTAIN) |
                (1ULL << SOURCE_PROPERTY_ENTRY_SUBJECT_POWER)));
}

__device__ unsigned long long source_condition_fields(int condition) {
    if (condition == COND_SOURCE_CAST_BY_CONTROLLER) {
        return 1ULL << SOURCE_PROPERTY_CAST_PLAYER;
    }
    if (condition == COND_SOURCE_TIME_COUNTER) {
        return 1ULL << F_TIME_COUNTERS;
    }
    if (condition == COND_SOURCE_NONTOKEN) {
        return 1ULL << F_TOKEN;
    }
    return condition == COND_SOURCE_NOT_PREPARED ? (1ULL << SOURCE_PROPERTY_PREPARED) : 0;
}

__device__ unsigned long long referenced_source_fields(
    const SourceInfoState &state, int slot, int incarnation) {
    unsigned long long mask = 0;
    if (state.prospective_source == slot && state.prospective_incarnation == incarnation) {
        mask |= source_program_fields(state, state.prospective_program);
    }
    for (int index = 0; index < state.header[H_SUBSCRIPTION_COUNT]; ++index) {
        const int *row = state.subscriptions + index * SUB_WORDS;
        if (!row[SUB_ACTIVE] || !row[SUB_ENABLED] || row[SUB_STATIC_RULE] || !row[SUB_EVENT] ||
            (row[SUB_SOURCE_BINDING] == BIND_COPIABLE_ADDITION &&
                row[SUB_COPY_LAYER_TIMESTAMP] !=
                    copiable_layer_timestamp(state.effects, slot, incarnation))) {
            continue;
        }
        int source = row[SUB_SOURCE], lifetime = row[SUB_INCARNATION];
        if (row[SUB_SOURCE_BINDING] == BIND_EQUIPPED_CREATURE) {
            source = equipped_recipient(state.objects, state.slots, source, lifetime);
            if (source < 0) {
                fail(state.header, ERR_UNKNOWN);
                return 0;
            }
            if (!source) {
                continue;
            }
            lifetime = state.objects[source * OBJECT_WORDS + F_INCARNATION];
        }
        if (source == slot && lifetime == incarnation) {
            mask |= source_program_fields(state, row[SUB_PROGRAM]) |
                    source_condition_fields(row[SUB_CONDITION]);
            if ((row[SUB_PREDICATE] & PRED_QUAL_BASE_MASK) == PRED_ENCHANTED_SUBJECT) {
                mask |= (1ULL << F_ATTACHED) | (1ULL << F_ATTACHED_INCARNATION);
            }
        }
    }
    // Event-subject references use the occurrence lifetime, not arrival +1.
    // They retain only the information actually consumed at resolution.
    for (int index = 0; index < QUEUE; ++index) {
        const int *row = state.pending + index * FRAME_WORDS;
        if (row[FR_VALID] && row[FR_EVENT_SUBJECT] == slot &&
            row[FR_EVENT_SUBJECT_INCARNATION] == incarnation) {
            const int *requirements =
                state.requirements + row[FR_PROGRAM] * SOURCE_REQUIREMENT_WORDS;
            unsigned long long fields = (unsigned int)requirements[0] |
                                        ((unsigned long long)(unsigned int)requirements[1] << 32);
            if (fields & (1ULL << SOURCE_PROPERTY_EVENT_SUBJECT_CONTROLLER)) {
                mask |= 1ULL << F_CONTROLLER;
            }
            if (fields & (1ULL << SOURCE_PROPERTY_EVENT_SUBJECT_DAMAGE)) {
                mask |= (1ULL << F_CONTROLLER) | (1ULL << F_CREATURE) |
                        (1ULL << (OBJECT_WORDS + STAT_KEYWORDS));
            }
        }
    }
    for (int index = 0; index < state.header[H_STACK_COUNT]; ++index) {
        const int *row = state.stack + index * FRAME_WORDS;
        if (row[FR_VALID] && row[FR_EVENT_SUBJECT] == slot &&
            row[FR_EVENT_SUBJECT_INCARNATION] == incarnation) {
            const int *requirements =
                state.requirements + row[FR_PROGRAM] * SOURCE_REQUIREMENT_WORDS;
            unsigned long long fields = (unsigned int)requirements[0] |
                                        ((unsigned long long)(unsigned int)requirements[1] << 32);
            if (fields & (1ULL << SOURCE_PROPERTY_EVENT_SUBJECT_CONTROLLER)) {
                mask |= 1ULL << F_CONTROLLER;
            }
            if (fields & (1ULL << SOURCE_PROPERTY_EVENT_SUBJECT_DAMAGE)) {
                mask |= (1ULL << F_CONTROLLER) | (1ULL << F_CREATURE) |
                        (1ULL << (OBJECT_WORDS + STAT_KEYWORDS));
            }
        }
    }
    if (state.header[H_PENDING_COUNT]) {
        for (int index = 0; index < QUEUE; ++index) {
            const int *row = state.pending + index * FRAME_WORDS;
            if (row[FR_VALID] && row[FR_EVENT_SUBJECT] == slot &&
                row[FR_EVENT_SUBJECT_INCARNATION] + 1 == incarnation) {
                mask |= entry_subject_fields(state, row[FR_PROGRAM]);
            }
            if (row[FR_VALID] && row[FR_SOURCE] == slot && row[FR_INCARNATION] == incarnation) {
                mask |= source_program_fields(state, row[FR_PROGRAM]) |
                        source_condition_fields(row[FR_CONDITION]);
            }
        }
    }
    for (int index = 0; index < state.header[H_STACK_COUNT]; ++index) {
        const int *row = state.stack + index * FRAME_WORDS;
        if (row[FR_VALID] && row[FR_EVENT_SUBJECT] == slot &&
            row[FR_EVENT_SUBJECT_INCARNATION] + 1 == incarnation) {
            mask |= entry_subject_fields(state, row[FR_PROGRAM]);
        }
        if (row[FR_VALID] && row[FR_SOURCE] == slot && row[FR_INCARNATION] == incarnation) {
            mask |= source_program_fields(state, row[FR_PROGRAM]) |
                    source_condition_fields(row[FR_CONDITION]);
        }
    }
    return mask;
}

__device__ int find_source_fact(
    const SourceInfoState &state, int slot, int incarnation, int property) {
    for (int index = 0; index < SOURCE_FACTS; ++index) {
        const int *row = state.facts + index * SOURCE_FACT_WORDS;
        if (row[LKI_SOURCE] == slot && row[LKI_INCARNATION] == incarnation &&
            row[LKI_PROPERTY] == property) {
            return index;
        }
    }
    return -1;
}

__device__ bool source_fact_referenced(const SourceInfoState &state, const int *row) {
    return row[LKI_SOURCE] > 0 &&
           (referenced_source_fields(state, row[LKI_SOURCE], row[LKI_INCARNATION]) &
               (1ULL << row[LKI_PROPERTY]));
}

__device__ int source_fact_space(const SourceInfoState &state) {
    int free = 0;
    for (int index = 0; index < SOURCE_FACTS; ++index) {
        const int *row = state.facts + index * SOURCE_FACT_WORDS;
        free += !source_fact_referenced(state, row);
    }
    return free;
}

__device__ int required_departure_facts(const SourceInfoState &state, int slot) {
    const int *object = state.objects + slot * OBJECT_WORDS;
    unsigned long long mask = referenced_source_fields(state, slot, object[F_INCARNATION]);
    int count = 0;
    for (int property = 0; property < SOURCE_PROPERTIES; ++property) {
        if ((mask & (1ULL << property)) &&
            find_source_fact(state, slot, object[F_INCARNATION], property) < 0) {
            ++count;
        }
    }
    return count;
}

__device__ bool preflight_source_fact_space(const SourceInfoState &state, int needed) {
    if (state.header[H_MODE] == M_ERROR) {
        return false;
    }
    if (needed && needed > source_fact_space(state)) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    return state.header[H_MODE] != M_ERROR;
}

__device__ bool current_source_property(
    const SourceInfoState &state, int slot, int property, int &value) {
    const int *object = state.objects + slot * OBJECT_WORDS;
    if (property < 0 || property >= SOURCE_PROPERTIES) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    if (property == SOURCE_PROPERTY_COPY_LAYER) {
        value = copiable_layer_timestamp(state.effects, slot, object[F_INCARNATION]);
        return true;
    }
    if (property == SOURCE_PROPERTY_CAST_PLAYER) {
        const int *history = state.turn_objects + slot * TURN_OBJECT_WORDS;
        value = history[TO_CAST_PLAYER];
        return history[TO_CAST_LIFETIME] == object[F_INCARNATION] && value >= 0 &&
               value <= PLAYER_COUNT;
    }
    if (property == SOURCE_PROPERTY_ENTRY_SUBJECT_POWER) {
        property = OBJECT_WORDS + STAT_POWER;
    }
    if (property == SOURCE_PROPERTY_ENTRY_SUBJECT_MOUNTAIN) {
        const int *stats = state.stats + slot * STAT_WORDS;
        value = stats[STAT_MOUNTAIN];
        return stats[STAT_INCARNATION] == object[F_INCARNATION] && value >= 0;
    }
    if (property == SOURCE_PROPERTY_PREPARED) {
        int designation = state.turn_objects[slot * TURN_OBJECT_WORDS + TO_PREPARATION_LIFETIME];
        if (object[F_ZONE] != Z_BATTLEFIELD || designation < 0 ||
            (designation && designation != object[F_INCARNATION])) {
            return false;
        }
        value = designation != 0;
        return true;
    }
    if (property < OBJECT_WORDS) {
        value = object[property];
        return value >= 0;
    }
    const int *stats = state.stats + slot * STAT_WORDS;
    int field = property - OBJECT_WORDS;
    if (field == STAT_POWER || field == STAT_TOUGHNESS) {
        if (!(field == STAT_POWER ? current_power_known(stats) : current_toughness_known(stats)) ||
            stats[STAT_INCARNATION] != object[F_INCARNATION]) {
            return false;
        }
        long long power = 0, toughness = 0;
        if (!current_power_toughness(state.header, state.objects, stats, state.effects, slot,
                {state.effects, state.objects, state.subscriptions,
                    state.header[H_SUBSCRIPTION_COUNT], state.slots, state.stats,
                    state.header[H_ACTIVE],
                    {state.definitions, state.definition_count, state.colors,
                        state.search_definitions, state.search_definition_count}},
                power, toughness)) {
            return false;
        }
        value = int(field == STAT_POWER ? power : toughness);
    } else {
        value = field == STAT_KEYWORDS
                    ? current_keyword_mask(stats, state.effects, slot, object[F_INCARNATION],
                          {state.effects, state.objects, state.subscriptions,
                              state.header[H_SUBSCRIPTION_COUNT], state.slots, state.stats,
                              state.header[H_ACTIVE]},
                          state.header + H_NONCOMBAT_DAMAGE_RECEIVED0)
                    : stats[field];
    }
    if (field == STAT_TYPES || field == STAT_MANA_VALUE || field == STAT_CURRENT_COLORS ||
        field == STAT_SUBTYPES) {
        return stats[STAT_INCARNATION] == object[F_INCARNATION] && value >= 0;
    }
    bool keywords = field == STAT_KEYWORDS || field == STAT_UNDERLYING_KEYWORDS;
    return stats[STAT_INCARNATION] == object[F_INCARNATION] &&
           (keywords ? (field == STAT_KEYWORDS ? current_keywords_known(stats)
                                               : stats[STAT_KEYWORDS_KNOWN] == 1) &&
                           value >= 0
                     : (field == STAT_POWER          ? current_power_known(stats)
                           : field == STAT_TOUGHNESS ? current_toughness_known(stats)
                                                     : current_pt_known(stats)));
}

__device__ bool retain_departing_source(
    const SourceInfoState &state, int slot, bool preserve_captured) {
    int needed = required_departure_facts(state, slot);
    if (!preflight_source_fact_space(state, needed)) {
        return false;
    }
    const int *object = state.objects + slot * OBJECT_WORDS;
    int incarnation = object[F_INCARNATION];
    unsigned long long mask = referenced_source_fields(state, slot, incarnation);
    for (int property = 0; property < SOURCE_PROPERTIES; ++property) {
        if (!(mask & (1ULL << property))) {
            continue;
        }
        int index = find_source_fact(state, slot, incarnation, property);
        if (preserve_captured && index >= 0) {
            continue;
        }
        if (index < 0) {
            for (int candidate = 0; candidate < SOURCE_FACTS; ++candidate) {
                if (!source_fact_referenced(state, state.facts + candidate * SOURCE_FACT_WORDS)) {
                    index = candidate;
                    break;
                }
            }
        }
        if (index < 0) {
            fail(state.header, ERR_CAPACITY);
            return false;
        }
        int *row = state.facts + index * SOURCE_FACT_WORDS;
        row[LKI_SOURCE] = slot;
        row[LKI_INCARNATION] = incarnation;
        row[LKI_PROPERTY] = property;
        row[LKI_KNOWN] = current_source_property(state, slot, property, row[LKI_VALUE]);
    }
    return state.header[H_MODE] != M_ERROR;
}

__device__ bool read_source_information(
    const SourceInfoState &state, int slot, int incarnation, int slots, int property, int &value) {
    bool current = slot > 0 && slot < slots &&
                   state.objects[slot * OBJECT_WORDS + F_INCARNATION] == incarnation;
    int zone = current ? state.objects[slot * OBJECT_WORDS + F_ZONE] : Z_VOID;
    bool public_zone = zone == Z_BATTLEFIELD || zone == Z_GRAVEYARD || zone == Z_EXILE ||
                       zone == Z_STACK || zone == Z_COMMAND;
    if (current && public_zone) {
        if (!current_source_property(state, slot, property, value)) {
            if (state.header[H_MODE] != M_ERROR) {
                fail(state.header, ERR_UNKNOWN);
            }
            return false;
        }
        return true;
    }
    int index = find_source_fact(state, slot, incarnation, property);
    if (index < 0) {
        fail(state.header, ERR_LKI_REQUIRED);
        return false;
    }
    const int *row = state.facts + index * SOURCE_FACT_WORDS;
    if (!row[LKI_KNOWN]) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    value = row[LKI_VALUE];
    return true;
}

// Count current controlled lands of a named land subtype, independently of
// Basic supertype, printed face, cardness and whether the land is a creature.
// Unknown membership can prove neither a positive contribution nor absence.
__device__ int controlled_other_land_types(const SourceInfoState &state, int controller, int types,
    int minimum, int excluded_slot, long long excluded_incarnation) {
    if (minimum < 0 || types <= 0 || (types & ~31) || excluded_slot <= 0 ||
        excluded_slot >= state.slots || excluded_incarnation <= 0 ||
        excluded_incarnation > 2147483647LL) {
        return -2;
    }
    if (controller < 0 || controller >= PLAYER_COUNT) {
        return -1;
    }
    int certain = 0, possible = 0;
    for (int slot = 1; slot < state.slots; ++slot) {
        const int *object = state.objects + slot * OBJECT_WORDS;
        if ((slot == excluded_slot && object[F_INCARNATION] == excluded_incarnation) ||
            (object[F_ZONE] >= 0 && object[F_ZONE] != Z_BATTLEFIELD) ||
            (object[F_CONTROLLER] >= 0 && object[F_CONTROLLER] != controller)) {
            continue;
        }
        const int *stats = state.stats + slot * STAT_WORDS;
        bool current = stats[STAT_INCARNATION] == object[F_INCARNATION];
        int permanent_types = current ? stats[STAT_TYPES] : -1;
        int land_types = current ? stats[STAT_BASIC_LAND_TYPES] : -1;
        if ((permanent_types >= 0 && !(permanent_types & TYPE_LAND)) ||
            (land_types >= 0 && (land_types & types) != types)) {
            continue;
        }
        bool exclusion_known = slot != excluded_slot || object[F_INCARNATION] >= 0;
        if (object[F_ZONE] == Z_BATTLEFIELD && object[F_CONTROLLER] == controller &&
            permanent_types >= 0 && land_types >= 0 && exclusion_known) {
            ++certain;
        } else {
            ++possible;
        }
    }
    return certain >= minimum ? 1 : (certain + possible >= minimum ? -1 : 0);
}

__device__ int event_condition_matches(const SourceInfoState &state, int kind, int minimum,
    int source, int incarnation, int controller, int event_subject, int event_incarnation) {
    if (kind == COND_CONTROLLER_OTHER_FORESTS_AT_LEAST) {
        return controlled_other_land_types(state, controller, BASIC_LAND_TYPE_FOREST, minimum,
            event_subject, (long long)event_incarnation + 1);
    }
    return source_condition_matches(state, kind, minimum, source, incarnation, controller);
}

// Source-only intervening-if conditions retain their existing current/LKI API.
__device__ int source_condition_matches(const SourceInfoState &state, int kind, int minimum,
    int source, int incarnation, int controller) {
    if (kind == COND_SOURCE_TIME_COUNTER) {
        int counters = -1;
        if (minimum != 0) {
            return -2;
        }
        if (!read_source_information(
                state, source, incarnation, state.slots, F_TIME_COUNTERS, counters) ||
            counters < 0) {
            return -1;
        }
        return counters > 0;
    }
    if (kind == COND_SOURCE_CAST_BY_CONTROLLER) {
        if (minimum != 0) {
            return -2;
        }
        int caster = -1;
        if (controller < 0 || controller >= PLAYER_COUNT ||
            !read_source_information(
                state, source, incarnation, state.slots, SOURCE_PROPERTY_CAST_PLAYER, caster)) {
            return -1;
        }
        return caster == controller + 1;
    }
    if (kind == COND_CONTROLLER_GAINED_LIFE) {
        if (minimum != 0) {
            return -2;
        }
        if (controller < 0 || controller >= PLAYER_COUNT) {
            return -1;
        }
        if (state.header[H_LIFE_GAINED0 + controller] > 0) {
            return 1;
        }
        return (state.header[H_LIFE_GAINED_KNOWN] & (1 << controller)) ? 0 : -1;
    }
    if (kind == COND_CONTROLLER_LANDS_AT_LEAST) {
        if (minimum < 0) {
            return -2;
        }
        if (controller < 0 || controller >= PLAYER_COUNT) {
            return -1;
        }
        if (!minimum) {
            return 1;
        }
        int lands = 0;
        int possible = 0;
        for (int slot = 1; slot < state.slots; ++slot) {
            const int *object = state.objects + slot * OBJECT_WORDS;
            if (object[F_ZONE] >= 0 && object[F_ZONE] != Z_BATTLEFIELD) {
                continue;
            }
            int current_controller = object[F_CONTROLLER];
            if (current_controller >= 0 && current_controller < PLAYER_COUNT &&
                current_controller != controller) {
                continue;
            }
            const int *stats = state.stats + slot * STAT_WORDS;
            int types = stats[STAT_INCARNATION] == object[F_INCARNATION] ? stats[STAT_TYPES] : -1;
            if (types >= 0 && !(types & TYPE_LAND)) {
                continue;
            }
            if (object[F_ZONE] == Z_BATTLEFIELD && current_controller == controller && types >= 0) {
                if (++lands >= minimum) {
                    return 1;
                }
            } else {
                ++possible;
            }
        }
        return lands + possible >= minimum ? -1 : 0;
    }
    if (kind == COND_CONTROLLER_NO_PLANESWALKER) {
        return minimum == 0 ? controller_lacks_permanent_type(state.objects, state.stats,
                                  state.slots, controller, TYPE_PLANESWALKER)
                            : -2;
    }
    if (kind == COND_OPPONENT_NONCOMBAT_DAMAGE_LAST_TURN) {
        if (minimum != 0) {
            return -2;
        }
        if (controller < 0 || controller >= PLAYER_COUNT) {
            return -1;
        }
        return state.header[H_LAST_NONCOMBAT_DAMAGE_RECEIVED0 + 1 - controller];
    }
    if (kind == COND_CONTROLLER_CAST_NO_SPELL) {
        if (minimum != 0) {
            return -2;
        }
        if (controller < 0 || controller >= PLAYER_COUNT) {
            return -1;
        }
        int activity = state.header[H_SPELL_ACTIVITY0 + controller];
        return activity == 0 ? 1 : activity == 1 ? 0 : -1;
    }
    if (kind == COND_CONTROLLER_DRAWS_AT_LEAST) {
        if (minimum < 0) {
            return -2;
        }
        if (controller < 0 || controller >= PLAYER_COUNT) {
            return -1;
        }
        int count = state.header[H_CARDS_DRAWN0 + controller];
        return count < 0 ? -1 : int(count >= minimum);
    }
    if (kind == COND_CONTROLLER_ACTIVATED_LOYALTY) {
        if (minimum != 0) {
            return -2;
        }
        if (controller < 0 || controller >= PLAYER_COUNT) {
            return -1;
        }
        return state.header[H_LOYALTY_ACTIVATED0 + controller];
    }
    if (kind == COND_SOURCE_NONTOKEN) {
        if (minimum != 0) {
            return -2;
        }
        int token = -1;
        if (!read_source_information(state, source, incarnation, state.slots, F_TOKEN, token)) {
            return -1;
        }
        return token == 0 ? 1 : token == 1 ? 0 : -1;
    }
    if (kind != COND_SOURCE_NOT_PREPARED) {
        return condition_matches(state.header, kind, minimum);
    }
    if (minimum != 0) {
        return -2;
    }
    int prepared = 0;
    return read_source_information(
               state, source, incarnation, state.slots, SOURCE_PROPERTY_PREPARED, prepared)
               ? !prepared
               : -1;
}

// The SPELL_CAST amount is the committed noncreature ordinal, not a counter
// amount or the number of listeners. Creature casts deliberately use zero.
__device__ int first_noncreature_cast(const int *event) {
    if (event[E_CREATURE] == 1) {
        return 0;
    }
    if (event[E_CREATURE] < 0 || event[E_AMOUNT] <= 0) {
        return -1;
    }
    return event[E_AMOUNT] == 1;
}

// ETB checks the world after entry (CR 603.6a); SPELL_CAST checks the
// committed post-cost world (CR 601.2i, 603.10). Existing departure consumers
// retain their before-event membership for lookback.
// This ephemeral view does not overwrite the subscriptions needed by the
// other occurrences in the same simultaneous group.

// Exact kinds retain their existing representation. Negative masks match a
// family through one subscription, preserving one ability-use history.
__device__ bool event_matches(int filter, int kind) {
    return filter >= 0 ? filter == kind : kind >= 0 && kind < 31 && ((-filter) & (1U << kind));
}

__device__ ListenerSource listener_source(
    const int *subscription, const int *event, const int *objects, int slots) {
    ListenerSource result = {subscription[SUB_SOURCE], subscription[SUB_INCARNATION],
        subscription[SUB_CONTROLLER], bool(subscription[SUB_ACTIVE]),
        bool(subscription[SUB_ENABLED]), true};
    if (subscription[SUB_SOURCE_BINDING] == BIND_DELAYED_NEXT_END ||
        subscription[SUB_SOURCE_BINDING] == BIND_DELAYED_NEXT_SPELL ||
        subscription[SUB_SOURCE_BINDING] == BIND_DELAYED_OPPONENT_ATTACK_GRANT ||
        subscription[SUB_SOURCE_BINDING] == BIND_DELAYED_ATTACK_DEFENSE ||
        subscription[SUB_SOURCE_BINDING] == BIND_DELAYED_SOURCE_COMBAT_DRAW) {
        return result;
    }
    // Own-discard abilities function in hand (CR 113.6k). The actual discard
    // occurrence is published after movement/disclosure, including replacements.
    // Bind that public destination lifetime; the resulting frame is independent
    // of the card's later location. Other movement events cannot enable it.
    if (subscription[SUB_SOURCE_ZONE] == Z_HAND && event[E_KIND] == EV_DISCARDED &&
        event_matches(subscription[SUB_EVENT], event[E_KIND])) {
        int slot = subscription[SUB_SOURCE];
        result.active =
            slot > 0 && slot < slots && slot == event[E_SUBJECT] && event[E_FROM_ZONE] == Z_HAND;
        if (result.active) {
            const int *object = objects + slot * OBJECT_WORDS;
            result.incarnation = event[E_INCARNATION];
            result.controller = event[E_PLAYER];
            result.enabled = true;
            result.active = object[F_DEFINITION] == subscription[SUB_DEFINITION] &&
                            object[F_INCARNATION] == result.incarnation;
        }
        return result;
    }
    if (subscription[SUB_SOURCE_BINDING] == BIND_COPIABLE_ADDITION &&
        !live_source(objects, result.slot, result.incarnation, slots)) {
        result.active = false;
        return result;
    }
    bool current_world = event[E_KIND] == EV_SPELL_CAST || event[E_KIND] == EV_BLOCK_DECLARED ||
                         (event[E_KIND] == EV_ZONE_CHANGED && event[E_TO_ZONE] == Z_BATTLEFIELD);
    if (current_world && event_matches(subscription[SUB_EVENT], event[E_KIND])) {
        int slot = subscription[SUB_SOURCE];
        if (slot <= 0 || slot >= slots) {
            result.active = false;
            return result;
        }
        const int *object = objects + slot * OBJECT_WORDS;
        result.incarnation = object[F_INCARNATION];
        result.controller =
            subscription[SUB_SOURCE_ZONE] == Z_BATTLEFIELD ? object[F_CONTROLLER] : object[F_OWNER];
        result.enabled =
            result.incarnation != subscription[SUB_INCARNATION] || subscription[SUB_ENABLED];
        result.active = result.enabled && object[F_ZONE] == subscription[SUB_SOURCE_ZONE] &&
                        object[F_DEFINITION] == subscription[SUB_DEFINITION];
    }
    if (result.active && result.enabled && event_matches(subscription[SUB_EVENT], event[E_KIND]) &&
        subscription[SUB_SOURCE_BINDING] == BIND_EQUIPPED_CREATURE) {
        int target =
            equipped_recipient(objects, slots, subscription[SUB_SOURCE], result.incarnation);
        result.known = target >= 0;
        result.active = target > 0;
        if (target > 0) {
            const int *recipient = objects + target * OBJECT_WORDS;
            result.slot = target;
            result.incarnation = recipient[F_INCARNATION];
            result.controller = recipient[F_CONTROLLER];
            result.known = result.controller >= 0 && result.controller < PLAYER_COUNT;
        }
    }
    return result;
}

// Transfers publish the departing lifetime. Arrival into the listener's source
// zone is its next lifetime (CR 400.7); other events name the lifetime directly.
__device__ bool event_subject_is_source(
    const int *subscription, const ListenerSource &source, const int *event) {
    if (event[E_SUBJECT] != source.slot) {
        return false;
    }
    long long incarnation = event[E_INCARNATION];
    if (event[E_KIND] == EV_ZONE_CHANGED && event[E_TO_ZONE] == subscription[SUB_SOURCE_ZONE]) {
        ++incarnation;
    }
    return incarnation == source.incarnation;
}

// Classify the listener's cause, not the whole movement packet. A leave-graveyard
// listener (FROM=graveyard, TO=any) is a CR603.10a look-back cause even when that
// card arrives on the battlefield. Explicit entry listeners and the entry arm
// of a shared enters-or-dies listener are CR603.6a causes.
__device__ bool entry_caused_listener(const int *subscription, const int *event) {
    return event[E_KIND] == EV_ZONE_CHANGED && event[E_TO_ZONE] == Z_BATTLEFIELD &&
           (subscription[SUB_TO_ZONE] == Z_BATTLEFIELD ||
               (subscription[SUB_PREDICATE] & PRED_QUAL_BASE_MASK) == PRED_SOURCE_ENTERS_OR_DIES);
}

// A static rule is active in the completed entry world, including newcomers.
// Its typed payload shares the existing static-value contract; no printed card
// identity, controller restriction, or new persistent state is needed.
__device__ int entry_trigger_suppressed(const SourceInfoState &world, const int *event) {
    bool unknown = false;
    for (int index = 0; index < world.header[H_SUBSCRIPTION_COUNT]; ++index) {
        const int *rule = world.subscriptions + index * SUB_WORDS;
        if (rule[SUB_STATIC_RULE] != STATIC_TYPES_ENTER_DONT_TRIGGER || rule[SUB_ENABLED] == 0) {
            continue;
        }
        int mask = rule[SUB_STATIC_VALUE];
        if (mask <= 0 || (mask & ~(TYPE_ARTIFACT | TYPE_CREATURE))) {
            return -2;
        }
        // Occurrence types are captured after the group's continuous refresh.
        // A known nonmatching entrant never needs unrelated source information.
        int types = event[E_ENTRY_TYPES];
        if (types > 0 && !((types - 1) & mask)) {
            continue;
        }
        int slot = rule[SUB_SOURCE];
        if (slot <= 0 || slot >= world.slots) {
            return -2;
        }
        const int *source = world.objects + slot * OBJECT_WORDS;
        if ((source[F_ZONE] >= 0 && source[F_ZONE] != Z_BATTLEFIELD) ||
            (source[F_INCARNATION] >= 0 && rule[SUB_INCARNATION] >= 0 &&
                source[F_INCARNATION] != rule[SUB_INCARNATION]) ||
            (source[F_DEFINITION] >= 0 && source[F_DEFINITION] != rule[SUB_DEFINITION]) ||
            ability_loss_timestamp(world.effects, world.objects, world.subscriptions,
                world.header[H_SUBSCRIPTION_COUNT], slot, world.slots)) {
            continue;
        }
        if (types <= 0 || source[F_ZONE] < 0 || source[F_INCARNATION] < 0 ||
            rule[SUB_INCARNATION] < 0 || source[F_DEFINITION] < 0 || rule[SUB_ENABLED] < 0) {
            unknown = true;
            continue;
        }
        return 1;
    }
    return unknown ? -1 : 0;
}

__device__ int matches(const int *subscription, const int *event, const int *objects, int slots,
    const int *header, const ListenerSource &source, const SourceInfoState &source_info) {
    if (!source.enabled || !event_matches(subscription[SUB_EVENT], event[E_KIND])) {
        return 0;
    }
    if (!source.known) {
        return -1;
    }
    if (!source.active) {
        return 0;
    }
    if (subscription[SUB_SOURCE_BINDING] == BIND_COPIABLE_ADDITION &&
        subscription[SUB_COPY_LAYER_TIMESTAMP] !=
            copiable_layer_timestamp(source_info.effects, source.slot, source.incarnation)) {
        return 0;
    }
    if (subscription[SUB_SOURCE_BINDING] == BIND_DELAYED_NEXT_END) {
        return event[E_KIND] == EV_PHASE_BEGAN && event[E_TURN_STEP] == STEP_END;
    }
    if (subscription[SUB_SOURCE_BINDING] == BIND_DELAYED_SOURCE_COMBAT_DRAW) {
        return subscription[SUB_HISTORY_TURN] == header[H_TURN] &&
               event_subject_is_source(subscription, source, event) && event[E_AMOUNT] > 0;
    }
    if (subscription[SUB_SOURCE_BINDING] == BIND_DELAYED_NEXT_SPELL) {
        if (subscription[SUB_HISTORY_TURN] != header[H_TURN] ||
            event[E_CONTROLLER] != source.controller) {
            return 0;
        }
        // Cast occurrences carry current spell types as mask+1, just as entry
        // occurrences do. Unknown is distinct from a known nonqualifying cast.
        int types = event[E_ENTRY_TYPES];
        return types <= 0 ? -1 : ((types - 1) & (TYPE_INSTANT | TYPE_SORCERY)) != 0;
    }
    if (subscription[SUB_SOURCE_BINDING] == BIND_DELAYED_OPPONENT_ATTACK_GRANT) {
        if (header[H_TURN] > subscription[SUB_HISTORY_TURN] &&
            header[H_ACTIVE] == source.controller) {
            return 0;
        }
        if (event[E_DEFENDER_KIND] != DEFENDER_PLAYER) {
            return 0;
        }
        if (source.controller < 0 || source.controller >= PLAYER_COUNT || event[E_DEFENDER] < 0 ||
            event[E_DEFENDER] >= PLAYER_COUNT) {
            return -1;
        }
        return event[E_DEFENDER] != source.controller;
    }
    if (subscription[SUB_SOURCE_BINDING] == BIND_DELAYED_ATTACK_DEFENSE ||
        subscription[SUB_SOURCE_BINDING] == BIND_DELAYED_SOURCE_COMBAT_DRAW) {
        if (header[H_TURN] > subscription[SUB_HISTORY_TURN] &&
            header[H_ACTIVE] == source.controller) {
            return 0;
        }
        if (event[E_DEFENDER_KIND] == DEFENDER_PLAYER) {
            return event[E_DEFENDER] == source.controller;
        }
        if (event[E_DEFENDER_KIND] != DEFENDER_PLANESWALKER) {
            return 0;
        }
        int defender = event[E_DEFENDER];
        if (!live_source(objects, defender, event[E_DEFENDER_INCARNATION], slots)) {
            return -1;
        }
        int controller = objects[defender * OBJECT_WORDS + F_CONTROLLER];
        return controller < 0 ? -1 : int(controller == source.controller);
    }
    int encoded_predicate = subscription[SUB_PREDICATE];
    int predicate = encoded_predicate & PRED_QUAL_BASE_MASK;
    int qualifier = encoded_predicate & ~PRED_QUAL_BASE_MASK;
    if (qualifier) {
        if ((qualifier != PRED_QUAL_TOKEN && qualifier != PRED_QUAL_NONTOKEN) ||
            event[E_KIND] != EV_ZONE_CHANGED) {
            return -2;
        }
    }
    // Amount and participant are independent selectors. A negative/zero change
    // cannot be a positive-placement trigger, even if its actor is unspecified.
    if (predicate == PRED_POSITIVE_AMOUNT && event[E_AMOUNT] <= 0) {
        return 0;
    }
    if (predicate == PRED_SOURCE_RECEIVES_DAMAGE_GROUP &&
        ((event[E_KIND] != EV_COMBAT_DAMAGE_CREATURE &&
             event[E_KIND] != EV_COMBAT_DAMAGE_PLANESWALKER &&
             event[E_KIND] != EV_NONCOMBAT_DAMAGE_PERMANENT) ||
            event[E_AMOUNT] <= 0 || event[E_RECIPIENT] != source.slot ||
            event[E_RECIPIENT_INCARNATION] != source.incarnation)) {
        return 0;
    }
    int relation = subscription[SUB_RELATION];
    bool actor = relation == REL_ACTOR_CONTROLLER;
    int player = event[E_KIND] == EV_PHASE_BEGAN || actor ? event[E_PLAYER] : event[E_CONTROLLER];
    bool known_relation = player >= 0 && player < PLAYER_COUNT && source.controller >= 0 &&
                          source.controller < PLAYER_COUNT;
    bool related = relation == REL_ANY ||
                   ((relation == REL_CONTROLLER || actor) && player == source.controller) ||
                   (relation == REL_OPPONENT && player != source.controller);
    if (known_relation && !related) {
        return 0;
    }
    if (predicate == PRED_OPPONENT_COMBAT_DURING_CONTROLLER_TURN) {
        if (event[E_KIND] != EV_COMBAT_DAMAGE_PLAYER || event[E_AMOUNT] <= 0) {
            return 0;
        }
        if (source.controller < 0 || source.controller >= PLAYER_COUNT || header[H_ACTIVE] < 0 ||
            header[H_ACTIVE] >= PLAYER_COUNT || event[E_PLAYER] < 0 ||
            event[E_PLAYER] >= PLAYER_COUNT) {
            return -1;
        }
        if (header[H_ACTIVE] != source.controller || event[E_PLAYER] == source.controller) {
            return 0;
        }
    }
    if (predicate == PRED_FIRST_NONCREATURE_CAST) {
        int result = first_noncreature_cast(event);
        if (result != 1) {
            return result;
        }
    }
    if (predicate == PRED_EQUIPMENT_OR_CONTROLLED_CREATURE_TARGET_CAST) {
        if (event[E_KIND] != EV_SPELL_CAST) {
            return -2;
        }
        int equipment = event[CAST_EVENT_EQUIPMENT];
        int target = event[CAST_EVENT_CONTROLLED_CREATURE_TARGET];
        if (equipment != 2 && target != 2) {
            return equipment == 0 || target == 0 ? -1 : 0;
        }
    }
    if (predicate == PRED_OPPONENT_OR_OPPONENT_CREATURE_TARGET_CAST) {
        if (event[E_KIND] != EV_SPELL_CAST) {
            return -2;
        }
        int target = event[CAST_EVENT_OPPONENT_OR_CREATURE_TARGET];
        if (target != 2) {
            return target == 0 ? -1 : 0;
        }
    }
    if (predicate == PRED_OPPONENT_NONCOMBAT_DAMAGE_GROUP) {
        if (event[E_KIND] != EV_NONCOMBAT_DAMAGE_PLAYER || event[E_AMOUNT] <= 0) {
            return 0;
        }
        if (source.controller < 0 || source.controller >= PLAYER_COUNT || event[E_PLAYER] < 0 ||
            event[E_PLAYER] >= PLAYER_COUNT) {
            return -1;
        }
        if (event[E_PLAYER] == source.controller) {
            return 0;
        }
    }
    if (event[E_KIND] == EV_PHASE_BEGAN) {
        if (!source_in_zone(
                objects, source.slot, source.incarnation, slots, subscription[SUB_SOURCE_ZONE]) ||
            event[E_TURN_STEP] != subscription[SUB_TURN_STEP]) {
            return 0;
        }
    } else if (!((subscription[SUB_FROM_ZONE] < 0 ||
                     subscription[SUB_FROM_ZONE] == event[E_FROM_ZONE]) &&
                   (subscription[SUB_TO_ZONE] < 0 ||
                       subscription[SUB_TO_ZONE] == event[E_TO_ZONE]))) {
        return 0;
    }
    if (event[E_KIND] != EV_PHASE_BEGAN && subscription[SUB_CREATURE] >= 0) {
        if (event[E_CREATURE] < 0) {
            return -1;
        }
        if (subscription[SUB_CREATURE] != event[E_CREATURE]) {
            return 0;
        }
    }
    int entry_types = subscription[SUB_ENTRY_TYPES];
    int entry_plains = subscription[SUB_ENTRY_PLAINS];
    if (entry_plains && (entry_plains < 1 || entry_plains > 2 || !entry_types)) {
        return -2;
    }
    if (entry_plains && event[E_ENTRY_PLAINS] > 0 && event[E_ENTRY_PLAINS] != entry_plains) {
        return 0;
    }
    if (entry_types) {
        int permanent = TYPE_ARTIFACT | TYPE_CREATURE | TYPE_ENCHANTMENT | TYPE_LAND |
                        TYPE_PLANESWALKER | TYPE_BATTLE;
        bool cast = event[E_KIND] == EV_SPELL_CAST;
        int allowed_types =
            cast ? permanent | TYPE_INSTANT | TYPE_SORCERY | TYPE_KINDRED : permanent;
        bool movement =
            event[E_KIND] == EV_ZONE_CHANGED &&
            (event[E_TO_ZONE] == Z_BATTLEFIELD ||
                (event[E_FROM_ZONE] == Z_BATTLEFIELD && event[E_TO_ZONE] == Z_GRAVEYARD));
        if (entry_types < 0 || (entry_types & ~allowed_types) || (!cast && !movement) ||
            (cast && entry_plains)) {
            return -2;
        }
        // Known type nonmatches and explicit self exclusions need no missing
        // controller/type facts. Unknown type evidence is checked only after
        // the existing relation and predicate exclusions have survived.
        if ((event[E_ENTRY_TYPES] > 0 && !((event[E_ENTRY_TYPES] - 1) & entry_types)) ||
            (predicate == PRED_OTHER_SUBJECT &&
                event_subject_is_source(subscription, source, event))) {
            return 0;
        }
    }
    // Unknown control matters only after the other event selectors survived.
    if (relation != REL_ANY && !known_relation) {
        return -1;
    }
    if (predicate == PRED_PLAYER_ATTACKS) {
        if (event[E_KIND] != EV_ATTACK_DECLARED) {
            return -2;
        }
        if (event[E_AMOUNT] <= 0) {
            return -1;
        }
        if (event[E_AMOUNT] != 1) {
            return 0;
        }
    } else if (predicate == PRED_ATTACKS_PLAYER_ALONE) {
        if (event[E_KIND] != EV_ATTACK_DECLARED || event[E_DEFENDER_KIND] != DEFENDER_PLAYER ||
            event[E_ATTACKERS_AT_PLAYER] != 1) {
            return 0;
        }
    } else if (predicate == PRED_SOURCE_SUBJECT || predicate == PRED_SOURCE_ENTERS_OR_DIES) {
        if (!event_subject_is_source(subscription, source, event)) {
            return 0;
        }
        if (predicate == PRED_SOURCE_ENTERS_OR_DIES) {
            if (event[E_KIND] != EV_ZONE_CHANGED) {
                return -2;
            }
            if (event[E_TO_ZONE] != Z_BATTLEFIELD &&
                !(event[E_FROM_ZONE] == Z_BATTLEFIELD && event[E_TO_ZONE] == Z_GRAVEYARD)) {
                return 0;
            }
        }
    } else if (predicate == PRED_SOURCE_OR_CREATURE_SUBJECT) {
        if (!event_subject_is_source(subscription, source, event)) {
            if (event[E_CREATURE] < 0) {
                return -1;
            }
            if (event[E_CREATURE] != 1) {
                return 0;
            }
        }
    } else if (predicate == PRED_ENCHANTED_SUBJECT) {
        int attached = 0, incarnation = 0;
        if (!read_source_information(
                source_info, source.slot, source.incarnation, slots, F_ATTACHED, attached) ||
            !read_source_information(source_info, source.slot, source.incarnation, slots,
                F_ATTACHED_INCARNATION, incarnation)) {
            return -1;
        }
        if (attached != event[E_SUBJECT] || incarnation != event[E_INCARNATION]) {
            return 0;
        }
    } else if (predicate == PRED_OTHER_SUBJECT) {
        if (event_subject_is_source(subscription, source, event)) {
            return 0;
        }
    } else if (predicate == PRED_LOYALTY_COST_REMOVED_AT_LEAST) {
        if (event[E_KIND] != EV_LOYALTY_ACTIVATED || subscription[SUB_PREDICATE_VALUE] <= 0) {
            return -2;
        }
        if (event[E_AMOUNT] < 0) {
            return -1;
        }
        if (event[E_AMOUNT] < subscription[SUB_PREDICATE_VALUE]) {
            return 0;
        }
    } else if (predicate == PRED_REPLICATE_CAST) {
        if (event[E_KIND] != EV_SPELL_CAST ||
            !event_subject_is_source(subscription, source, event)) {
            return 0;
        }
        int index =
            stack_instance_index(source_info.stack, header[H_STACK_COUNT], event[E_STACK_INSTANCE]);
        if (index < 0) {
            return -1;
        }
        return source_info.stack[index * FRAME_WORDS + FR_REPLICATE_COUNT] > 0;
    } else if (predicate == PRED_PREPARE_SPELL_CAST) {
        if (event[E_KIND] != EV_SPELL_CAST) {
            return -2;
        }
        int slot = event[E_SUBJECT];
        if (slot <= 0 || slot >= slots ||
            objects[slot * OBJECT_WORDS + F_INCARNATION] != event[E_INCARNATION]) {
            return -1;
        }
        const int *definition = find_card_definition(source_info.definitions,
            source_info.definition_count, objects[slot * OBJECT_WORDS + F_DEFINITION]);
        if (!definition) {
            return -1;
        }
        if (definition[CARD_CAST_PROFILE] != CAST_PROFILE_PREPARED_ONLY) {
            return 0;
        }
    } else if (predicate == PRED_ENTRY_BASIC_LAND_TYPES) {
        int required = subscription[SUB_PREDICATE_VALUE];
        if (event[E_KIND] != EV_ZONE_CHANGED || event[E_TO_ZONE] != Z_BATTLEFIELD ||
            required <= 0 || (required & ~31)) {
            return -2;
        }
        int value = event[ZONE_EVENT_BASIC_LAND_TYPES];
        if (value <= 0) {
            return -1;
        }
        if (value > 32) {
            return -2;
        }
        if (((value - 1) & required) != required) {
            return 0;
        }
    } else if (predicate == PRED_EVENT_SUBJECT_POWER_MIN) {
        if (event[E_KIND] != EV_ZONE_CHANGED || event[E_TO_ZONE] != Z_BATTLEFIELD ||
            subscription[SUB_PREDICATE_VALUE] < 0) {
            return -2;
        }
        int power = 0;
        if (!read_source_information(source_info, event[E_SUBJECT], event[E_INCARNATION] + 1, slots,
                OBJECT_WORDS + STAT_POWER, power)) {
            return -1;
        }
        return power >= subscription[SUB_PREDICATE_VALUE];
    } else if (predicate == PRED_EVENT_SUBJECT_PT_MAX) {
        int slot = event[E_SUBJECT];
        if (slot <= 0 || slot >= slots ||
            objects[slot * OBJECT_WORDS + F_INCARNATION] != event[E_INCARNATION]) {
            return -1;
        }
        int power = 0, toughness = 0;
        bool power_known =
            current_source_property(source_info, slot, OBJECT_WORDS + STAT_POWER, power);
        bool toughness_known =
            current_source_property(source_info, slot, OBJECT_WORDS + STAT_TOUGHNESS, toughness);
        if ((power_known && power <= subscription[SUB_PREDICATE_VALUE]) ||
            (toughness_known && toughness <= subscription[SUB_PREDICATE_VALUE])) {
            return source_info.header[H_MODE] == M_ERROR ? -1 : 1;
        }
        if (!power_known || !toughness_known) {
            return -1;
        }
        return 0;
    } else if (predicate == PRED_EVENT_SUBJECT_MANA_VALUE_MAX) {
        // This event selector is evaluated once, before creating the frame.
        // It is not an intervening-if and adds no resolution-time dependency.
        int value;
        if (subscription[SUB_PREDICATE_VALUE] < 0) {
            return -2;
        }
        if (!read_source_information(source_info, event[E_SUBJECT], event[E_INCARNATION], slots,
                OBJECT_WORDS + STAT_MANA_VALUE, value)) {
            return -1;
        }
        if (value > subscription[SUB_PREDICATE_VALUE]) {
            return 0;
        }
    } else if (predicate != PRED_NONE && predicate != PRED_POSITIVE_AMOUNT &&
               predicate != PRED_SOURCE_RECEIVES_DAMAGE_GROUP &&
               predicate != PRED_FIRST_NONCREATURE_CAST &&
               predicate != PRED_EQUIPMENT_OR_CONTROLLED_CREATURE_TARGET_CAST &&
               predicate != PRED_OPPONENT_OR_OPPONENT_CREATURE_TARGET_CAST &&
               predicate != PRED_OPPONENT_NONCOMBAT_DAMAGE_GROUP &&
               predicate != PRED_OPPONENT_COMBAT_DURING_CONTROLLER_TURN) {
        return -2;
    }
    if ((entry_types && event[E_ENTRY_TYPES] <= 0) ||
        (entry_plains && event[E_ENTRY_PLAINS] <= 0)) {
        return -1;
    }
    if (qualifier) {
        if (event[ZONE_EVENT_TOKEN] < 1 || event[ZONE_EVENT_TOKEN] > 2) {
            return -1;
        }
        int expected_token = qualifier == PRED_QUAL_TOKEN ? 2 : 1;
        if (event[ZONE_EVENT_TOKEN] != expected_token) {
            return 0;
        }
    }
    if (entry_caused_listener(subscription, event)) {
        int suppressed = entry_trigger_suppressed(source_info, event);
        if (suppressed) {
            return suppressed == 1 ? 0 : suppressed;
        }
    }
    int condition = event_condition_matches(source_info, subscription[SUB_CONDITION],
        subscription[SUB_CONDITION_MIN], source.slot, source.incarnation, source.controller,
        event[E_SUBJECT], event[E_INCARNATION]);
    if (condition != 1 || !subscription[SUB_TURN_LIMIT]) {
        return condition;
    }
    if (subscription[SUB_TURN_LIMIT] != 1) {
        return -2;
    }
    // A fresh lifetime has its own ability use. Within a simultaneous group,
    // used_incarnation is independent of the preserved before-event binding.
    if (subscription[SUB_USED_INCARNATION] != source.incarnation) {
        return 1;
    }
    if (subscription[SUB_USED_TURN] == -1 && subscription[SUB_HISTORY_TURN] == header[H_TURN]) {
        return -1;
    }
    return subscription[SUB_USED_TURN] == header[H_TURN] ? 0 : 1;
}
