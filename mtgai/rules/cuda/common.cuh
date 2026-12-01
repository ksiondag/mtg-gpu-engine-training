// Small stateless helpers shared by combined and separately compiled units.
// Borrowed public printings; no per-game storage or action permission implied.
struct PublicColorView {
    const int *rows;
    int count;
};
struct PublicCardTypesView {
    const int *rows;
    int count;
    PublicColorView colors = {nullptr, 0};
    const int *search_rows = nullptr;
    int search_count = 0;
};
__device__ inline const int *find_card_definition(const int *definitions, int count, int id) {
    for (int index = 0; index < count; ++index) {
        const int *row = definitions + index * CARD_WORDS;
        if (row[CARD_DEFINITION] == id) {
            return row;
        }
    }
    return nullptr;
}
__device__ inline bool source_in_zone(
    const int *objects, int slot, int incarnation, int slots, int zone) {
    return slot > 0 && slot < slots && objects[slot * OBJECT_WORDS + F_ZONE] == zone &&
           objects[slot * OBJECT_WORDS + F_INCARNATION] == incarnation;
}

// Three-valued public history query. A positive observation is sufficient;
// absent history is false only when both relevant kinds are known.
__device__ inline int player_looked_this_turn(const int *history, const int *known, int player) {
    if (player < 0 || player >= PLAYER_COUNT || history[player] < 0) {
        return -1;
    }
    int kinds = LOOK_SCRY | LOOK_SURVEIL;
    if (history[player] & kinds) {
        return 1;
    }
    return (known[player] & kinds) == kinds ? 0 : -1;
}

__device__ inline bool live_source(const int *objects, int slot, int incarnation, int slots) {
    return source_in_zone(objects, slot, incarnation, slots, Z_BATTLEFIELD);
}

__device__ inline void fail(int *header, int error);

__device__ inline bool library_banks_active(const int *header, int player) {
    return player >= 0 && player < PLAYER_COUNT && header[H_LIBRARY_BANK_COUNT0 + player] > 1;
}

// Unported order projections must stop at the outer operation, before mutation.
__device__ inline bool require_single_library_bank(int *header, int player) {
    if (library_banks_active(header, player)) {
        fail(header, ERR_UNSUPPORTED);
        return false;
    }
    return true;
}

// Reserve the entire reached transaction before any source/link mutation.
__device__ inline bool can_allocate_timestamps(int *header, int count) {
    if (header[H_EFFECT_TIMESTAMP] < 0) {
        fail(header, ERR_UNKNOWN);
        return false;
    }
    if (count < 0 || header[H_EFFECT_TIMESTAMP] > 2147483647 - count) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    return true;
}

// Current knowledge may be established by ability removal without claiming
// the unknown underlying abilities were observed. The root bit remains intact.
__device__ inline bool current_keywords_known(const int *stats) {
    return stats[STAT_KEYWORDS_KNOWN] == 1 || stats[STAT_ABILITY_LOSS_TIMESTAMP] > 0;
}

// All timestamps share H_EFFECT_TIMESTAMP. Source rows retain the timestamp
// of entry, or the newer Aura/Equipment attachment (CR 613.7a/e).
__device__ inline int aura_ability_loss_timestamp(
    const int *objects, const int *subscriptions, int count, int slot, int slots) {
    if (slot <= 0 || slot >= slots || objects[slot * OBJECT_WORDS + F_ZONE] != Z_BATTLEFIELD) {
        return 0;
    }
    int timestamp = 0;
    for (int index = 0; index < count; ++index) {
        const int *rule = subscriptions + index * SUB_WORDS;
        if (rule[SUB_STATIC_RULE] != STATIC_ENCHANTED_CREATURE_RESTRICTIONS || !rule[SUB_ENABLED] ||
            !live_source(objects, rule[SUB_SOURCE], rule[SUB_INCARNATION], slots)) {
            continue;
        }
        const int *aura = objects + rule[SUB_SOURCE] * OBJECT_WORDS;
        if (aura[F_DEFINITION] != rule[SUB_DEFINITION] || aura[F_ATTACHED] != slot ||
            aura[F_ATTACHED_INCARNATION] != objects[slot * OBJECT_WORDS + F_INCARNATION] ||
            aura[F_CREATURE] != 0 || objects[slot * OBJECT_WORDS + F_CREATURE] != 1) {
            continue;
        }
        timestamp = max(timestamp, rule[SUB_TIMESTAMP]);
    }
    return timestamp;
}
// Both persistent Aura rules and source-independent ending effects share layer 6.
__device__ inline int ability_loss_timestamp(const int *effects, const int *objects,
    const int *subscriptions, int count, int slot, int slots) {
    if (slot <= 0 || slot >= slots || objects[slot * OBJECT_WORDS + F_ZONE] != Z_BATTLEFIELD) {
        return 0;
    }
    int timestamp = aura_ability_loss_timestamp(objects, subscriptions, count, slot, slots);
    for (int index = 0; index < EFFECTS; ++index) {
        const int *effect = effects + index * EFFECT_WORDS;
        if (effect[FX_ACTIVE] && effect[FX_KIND] == FX_KIND_ABILITY_LOSS &&
            effect[FX_TARGET] == slot &&
            effect[FX_INCARNATION] == objects[slot * OBJECT_WORDS + F_INCARNATION]) {
            timestamp = max(timestamp, effect[FX_TIMESTAMP]);
        }
    }
    return timestamp;
}
__device__ inline void loyalty_change_event(
    int *event, const int *header, const int *objects, int slot, int delta, int player) {
    for (int word = 0; word < EVENT_WORDS; ++word) {
        event[word] = 0;
    }
    const int *obj = objects + slot * OBJECT_WORDS;
    event[E_KIND] = EV_LOYALTY_CHANGED;
    event[E_SUBJECT] = slot;
    event[E_INCARNATION] = obj[F_INCARNATION];
    event[E_CONTROLLER] = obj[F_CONTROLLER];
    event[E_CREATURE] = obj[F_CREATURE];
    event[E_PLAYER] = player;
    event[E_AMOUNT] = delta;
    event[E_TURN_STEP] = header[H_TURN_STEP];
    event[E_TURN] = header[H_TURN];
    event[E_GROUP] = header[H_BOUNDARY_GROUP];
}

// Attachment grants belong to the exact attached creature lifetime.
// 0 means no recipient, -1 means missing public information.
__device__ inline int attached_creature_recipient(
    const int *objects, int slots, int source, int incarnation) {
    if (!live_source(objects, source, incarnation, slots)) {
        return 0;
    }
    const int *attachment = objects + source * OBJECT_WORDS;
    int target = attachment[F_ATTACHED], lifetime = attachment[F_ATTACHED_INCARNATION];
    if (target < 0 || (target > 0 && lifetime <= 0)) {
        return -1;
    }
    if (!target || target == source || attachment[F_CREATURE] == 1 ||
        !live_source(objects, target, lifetime, slots)) {
        return 0;
    }
    int creature = objects[target * OBJECT_WORDS + F_CREATURE];
    return attachment[F_CREATURE] < 0 || creature < 0 ? -1 : creature == 1 ? target : 0;
}

// Retain the existing Equipment interface for granted source bindings.
__device__ inline int equipped_recipient(
    const int *objects, int slots, int source, int incarnation) {
    return attached_creature_recipient(objects, slots, source, incarnation);
}

// Return -1 for unknown history and -2 for an unsupported condition, rather
// than turning missing information into a false predicate.
__device__ inline int condition_matches(const int *header, int kind, int minimum) {
    if (kind == COND_NONE) {
        return 1;
    }
    if (kind == COND_DEATHS_AT_LEAST && minimum >= 0) {
        return header[H_CREATURE_DEATHS] < 0 ? -1 : int(header[H_CREATURE_DEATHS] >= minimum);
    }
    return -2;
}

__device__ inline void fail(int *header, int error) {
    header[H_ERROR] = error;
    header[H_MODE] = M_ERROR;
}

__device__ inline void trace(int *header, int *output, int kind, int source, int incarnation,
    int instance, int value, int total, int group, bool enabled) {
    if (!enabled) {
        return;
    }
    if (header[H_TRACE_COUNT] >= TRACES) {
        fail(header, ERR_CAPACITY);
        return;
    }
    int *row = output + header[H_TRACE_COUNT]++ * TRACE_WORDS;
    row[0] = kind;
    row[1] = source;
    row[2] = incarnation;
    row[3] = instance;
    row[4] = value;
    row[5] = total;
    row[6] = group;
}

// CR 307.1/602.5d: priority is checked by the action boundary; these shared
// restrictions additionally govern lands, slow spells and sorcery-only abilities.
__device__ inline bool sorcery_timing(const int *header, int player) {
    return player == header[H_ACTIVE] && !header[H_STACK_COUNT] &&
           (header[H_TURN_STEP] == STEP_FIRST_MAIN || header[H_TURN_STEP] == STEP_SECOND_MAIN);
}

// P/T knowledge belongs to each axis of this exact lifetime. Joint consumers
// remain conservative; partial states cannot supply the missing characteristic.
__device__ inline bool current_pt_known(const int *stats) {
    return stats[STAT_KNOWN] == PT_KNOWLEDGE_BOTH;
}
__device__ inline bool current_power_known(const int *stats) {
    return current_pt_known(stats) || stats[STAT_KNOWN] == PT_KNOWLEDGE_POWER_ONLY;
}
__device__ inline bool current_toughness_known(const int *stats) {
    return current_pt_known(stats) || stats[STAT_KNOWN] == PT_KNOWLEDGE_TOUGHNESS_ONLY;
}

// Shared typed +1/+1-counter threshold for static and resolving recipients.
// A zero field/minimum pair means no counter criterion.
__device__ inline int recipient_counter_matches(const int *object, int field, int minimum) {
    if (field == 0) {
        return minimum == 0 ? 1 : -1;
    }
    if (field != F_COUNTERS + 1 || minimum <= 0 || object[F_COUNTERS] < 0) {
        return -1;
    }
    return object[F_COUNTERS] >= minimum;
}

// A known matching permanent proves presence despite other relevant unknowns.
__device__ inline int controller_lacks_permanent_type(
    const int *objects, const int *stats, int slots, int controller, int type) {
    if (controller < 0 || controller >= PLAYER_COUNT) {
        return -1;
    }
    bool unknown = false;
    for (int slot = 1; slot < slots; ++slot) {
        const int *object = objects + slot * OBJECT_WORDS;
        if (object[F_ZONE] >= 0 && object[F_ZONE] != Z_BATTLEFIELD) {
            continue;
        }
        int current_controller = object[F_CONTROLLER];
        if (current_controller >= 0 && current_controller < PLAYER_COUNT &&
            current_controller != controller) {
            continue;
        }
        const int *stat = stats + slot * STAT_WORDS;
        int types = stat[STAT_INCARNATION] == object[F_INCARNATION] ? stat[STAT_TYPES] : -1;
        if (types >= 0 && !(types & type)) {
            continue;
        }
        if (object[F_ZONE] == Z_BATTLEFIELD && types >= 0 && current_controller == controller) {
            return 0;
        }
        unknown = true;
    }
    return unknown ? -1 : 1;
}

// A copy layer is an immutable snapshot, separate from current layer-6/7
// modifiers. Zero selects the permanent's original copiable additions.
__device__ inline int copiable_layer_timestamp(const int *effects, int source, int incarnation) {
    int timestamp = 0;
    for (int index = 0; index < EFFECTS; ++index) {
        const int *row = effects + index * EFFECT_WORDS;
        if (row[FX_ACTIVE] == 1 && row[FX_KIND] == FX_KIND_COPY_UNTIL_END &&
            row[FX_TARGET] == source && row[FX_INCARNATION] == incarnation) {
            timestamp = max(timestamp, row[FX_TIMESTAMP]);
        }
    }
    return timestamp;
}

// CR303.4/702.5: enchant restrictions are independent of targeting protection.
__device__ inline int enchant_host_legal(
    const int *objects, const int *stats, int slots, int aura, int host, int filter) {
    if (host <= 0 || host >= slots || host == aura) {
        return 0;
    }
    const int *object = objects + host * OBJECT_WORDS;
    if (object[F_ZONE] != Z_BATTLEFIELD) {
        return object[F_ZONE] < 0 ? -1 : 0;
    }
    if (filter == TARGET_FILTER_CREATURE) {
        const int *current = stats ? stats + host * STAT_WORDS : nullptr;
        if (current && current[STAT_INCARNATION] == object[F_INCARNATION] &&
            current[STAT_TYPES] >= 0) {
            return int((current[STAT_TYPES] & TYPE_CREATURE) != 0);
        }
        return object[F_CREATURE] < 0 ? -1 : int(object[F_CREATURE] == 1);
    }
    if (filter != TARGET_FILTER_ARTIFACT_OR_NONAURA_ENCHANTMENT) {
        return -2;
    }
    const int *current = stats ? stats + host * STAT_WORDS : nullptr;
    if (!current || current[STAT_INCARNATION] != object[F_INCARNATION] || current[STAT_TYPES] < 0) {
        return -1;
    }
    int types = current[STAT_TYPES];
    if (types & TYPE_ARTIFACT) {
        return 1;
    }
    if (!(types & TYPE_ENCHANTMENT)) {
        return 0;
    }
    return current[STAT_AURA] < 0 ? -1 : int(current[STAT_AURA] == 0);
}
