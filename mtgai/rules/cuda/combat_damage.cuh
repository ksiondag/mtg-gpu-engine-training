// Damage packets reuse the current event buffer. No per-slot damage matrix or
// per-thread local packet array is allocated. Events are published only after
// the complete assignment has been checked and all damage has been applied.
__device__ bool deals_in_step(const int *header, const int *row, const int *state) {
    int keywords = state[STAT_KEYWORDS];
    return header[H_TURN_STEP] == STEP_FIRST_STRIKE_DAMAGE
               ? (keywords & (KW_FIRST_STRIKE | KW_DOUBLE_STRIKE)) != 0
               : !header[H_FIRST_DAMAGE_STARTED] || !row[CB_FIRST_STEP_MEMBER] ||
                     (keywords & KW_DOUBLE_STRIKE);
}

// Pending combat request wire contract: -1
// uses this lifetime's known positive power; INT_MIN..-2 encode INT_MAX..1. Published
// damage is nonnegative. Use wide arithmetic at both signed-int32 endpoints.
__device__ int encode_pending_assignment_total(int *header, int total) {
    if (total <= 0) {
        fail(header, ERR_PROGRAM);
        return -1;
    }
    return int(-(long long)total - 1);
}

__device__ bool decode_pending_assignment_total(
    int *header, const int *objects, const int *stats, const int *event, int slots, int &total) {
    int amount = event[E_AMOUNT];
    if (amount == -1) {
        int source = event[E_SUBJECT], incarnation = event[E_INCARNATION];
        if (!live_source(objects, source, incarnation, slots) ||
            stats[source * STAT_WORDS + STAT_INCARNATION] != incarnation ||
            !current_power_known(stats + source * STAT_WORDS)) {
            fail(header, ERR_UNKNOWN);
            return false;
        }
        total = stats[source * STAT_WORDS + STAT_POWER];
        if (total <= 0) {
            fail(header, ERR_COMMAND);
            return false;
        }
        return true;
    }
    if (amount >= 0) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    total = int(-(long long)amount - 1);
    return true;
}

// Query a printed source-local permission only on its exact live lifetime.
// Refreshed subscription enablement and current ability loss remain authoritative.
__device__ bool source_combat_assignment_rule(const int *effects, const int *header,
    const int *objects, const int *subscriptions, int slot, int rule_kind, int slots) {
    for (int index = 0; index < header[H_SUBSCRIPTION_COUNT]; ++index) {
        const int *rule = subscriptions + index * SUB_WORDS;
        if (rule[SUB_SOURCE] == slot && rule[SUB_STATIC_RULE] == rule_kind && rule[SUB_ACTIVE] &&
            rule[SUB_ENABLED] && live_source(objects, slot, rule[SUB_INCARNATION], slots) &&
            objects[slot * OBJECT_WORDS + F_DEFINITION] == rule[SUB_DEFINITION] &&
            !ability_loss_timestamp(
                effects, objects, subscriptions, header[H_SUBSCRIPTION_COUNT], slot, slots)) {
            return true;
        }
    }
    return false;
}

// CR 510.1: query the combat assignment basis without changing signed power.
__device__ int combat_assignment_amount(const int *effects, int *header, const int *objects,
    const int *stats, const int *subscriptions, int slot, int slots) {
    const int *state = stats + slot * STAT_WORDS;
    int permission = controlled_creature_combat_rule(effects, header, objects, subscriptions, slot,
        STATIC_CONTROLLER_TOUGHNESS_COMBAT_DAMAGE_IF_GREATER, slots);
    if (permission < 0) {
        fail(header, ERR_UNKNOWN);
        return 0;
    }
    int amount = permission && state[STAT_TOUGHNESS] > state[STAT_POWER] ? state[STAT_TOUGHNESS]
                                                                         : state[STAT_POWER];
    if (amount < 0 && source_combat_assignment_rule(effects, header, objects, subscriptions, slot,
                          STATIC_SELF_NEGATIVE_POWER_POSITIVE_COMBAT_DAMAGE, slots)) {
        long long positive = -(long long)amount;
        if (positive > 2147483647) {
            fail(header, ERR_CAPACITY);
            return 0;
        }
        return int(positive);
    }
    return amount;
}

enum { DAMAGE_RECIPIENT_SPLIT = -PLAYER_COUNT - 1 };

// CR 702.19b: marked damage reduces lethal assignment; indestructibility
// and effects changing damage actually dealt do not change this requirement.
__device__ long long trample_lethal_requirement(
    int *header, const int *objects, const int *stats, const int *combat, int attacker, int slots) {
    long long total = 0;
    for (int slot = 1; slot < slots; ++slot) {
        if (combat[slot * COMBAT_WORDS + CB_BLOCKING] != attacker ||
            combat_participant(header, objects, combat, slot, slots) != 2) {
            continue;
        }
        const int *state = stats + slot * STAT_WORDS;
        int marked = objects[slot * OBJECT_WORDS + F_DAMAGE];
        if (!current_pt_known(state) || marked < 0) {
            fail(header, ERR_UNKNOWN);
            return -1;
        }
        long long remaining = (long long)state[STAT_TOUGHNESS] - marked;
        if (remaining > 0) {
            total += stats[attacker * STAT_WORDS + STAT_KEYWORDS] & KW_DEATHTOUCH ? 1 : remaining;
        }
    }
    return total;
}

__device__ int damage_player(int *header, const int *combat_row) {
    int player = combat_row[CB_DEFENDER];
    if (player < 0 || player >= PLAYER_COUNT || !(header[H_LIFE_KNOWN] & (1 << player))) {
        fail(header, ERR_UNKNOWN);
        return 0;
    }
    return -player - 1;
}

__device__ int damage_defender(int *header, const int *combat_row) {
    if (combat_row[CB_DEFENDER_KIND] == DEFENDER_PLAYER) {
        return damage_player(header, combat_row);
    }
    if (combat_row[CB_DEFENDER_KIND] == DEFENDER_PLANESWALKER) {
        return combat_row[CB_DEFENDER]; // Already refreshed against type/lifetime/controller.
    }
    if (combat_row[CB_DEFENDER_KIND]) {
        fail(header, ERR_UNSUPPORTED);
    }
    return 0;
}

// With the admitted one-attacker-per-blocker relationships, a player option is
// possible only when power exceeds the blockers' remaining lethal requirements.
__device__ bool trample_defender_option(const int *effects, int *header, const int *objects,
    const int *stats, const int *combat, int source, int slots, const int *subscriptions) {
    const int *state = stats + source * STAT_WORDS;
    if (!(state[STAT_KEYWORDS] & KW_TRAMPLE)) {
        return false;
    }
    long long required = trample_lethal_requirement(header, objects, stats, combat, source, slots);
    if (required < 0 || combat_assignment_amount(effects, header, objects, stats, subscriptions,
                            source, slots) <= required) {
        return false;
    }
    return damage_defender(header, combat + source * COMBAT_WORDS) != 0;
}

// Positive: creature slot; -(player+1): player; zero: no assignment.
// The split sentinel requests a complete allocation among live blockers.
__device__ int damage_recipient(const int *effects, int *header, const int *objects,
    const int *stats, const int *combat, int slot, int slots, const int *subscriptions) {
    int role = combat_participant(header, objects, combat, slot, slots);
    if (role < 0) {
        fail(header, ERR_UNKNOWN);
        return 0;
    }
    if (!role) {
        return 0;
    }
    const int *row = combat + slot * COMBAT_WORDS;
    const int *state = stats + slot * STAT_WORDS;
    if (!current_pt_known(state) || !current_keywords_known(state) ||
        state[STAT_INCARNATION] != row[CB_INCARNATION]) {
        fail(header, ERR_UNKNOWN);
        return 0;
    }
    if (!deals_in_step(header, row, state) || combat_assignment_amount(effects, header, objects,
                                                  stats, subscriptions, slot, slots) <= 0) {
        return 0;
    }
    if (role == 2) {
        return row[CB_BLOCKING];
    }
    if (!row[CB_BLOCKED]) {
        return damage_defender(header, row);
    }
    int blocker = 0, blocker_count = 0;
    for (int other = 1; other < slots; ++other) {
        const int *candidate = combat + other * COMBAT_WORDS;
        if (candidate[CB_BLOCKING] == slot &&
            combat_participant(header, objects, combat, other, slots) == 2) {
            ++blocker_count;
            blocker = other;
        }
    }
    if (blocker_count > 1) {
        return DAMAGE_RECIPIENT_SPLIT;
    }
    if (state[STAT_KEYWORDS] & KW_TRAMPLE) {
        if (!blocker) {
            return damage_defender(header, row); // CR 702.19d; still historically blocked.
        }
        if (trample_defender_option(
                effects, header, objects, stats, combat, slot, slots, subscriptions)) {
            return DAMAGE_RECIPIENT_SPLIT;
        }
    }
    return blocker; // A nontrampling attacker with no live blocker assigns none.
}

__device__ void damage_packet(int *event, const int *header, const int *objects, const int *combat,
    int source, int recipient, int amount) {
    const int *obj = objects + source * OBJECT_WORDS;
    for (int word = 0; word < EVENT_WORDS; ++word) {
        event[word] = 0;
    }
    const int *row = combat + source * COMBAT_WORDS;
    bool walker = recipient > 0 && row[CB_ATTACKING] &&
                  row[CB_DEFENDER_KIND] == DEFENDER_PLANESWALKER && row[CB_DEFENDER] == recipient;
    event[E_KIND] = recipient < 0 ? EV_COMBAT_DAMAGE_PLAYER
                    : walker      ? EV_COMBAT_DAMAGE_PLANESWALKER
                                  : EV_COMBAT_DAMAGE_CREATURE;
    event[E_SUBJECT] = source;
    event[E_INCARNATION] = obj[F_INCARNATION];
    event[E_CONTROLLER] = obj[F_CONTROLLER];
    event[E_CREATURE] = 1;
    event[E_RECIPIENT] = recipient > 0 ? recipient : 0;
    event[E_RECIPIENT_INCARNATION] =
        recipient > 0 ? objects[recipient * OBJECT_WORDS + F_INCARNATION] : 0;
    event[E_PLAYER] =
        recipient < 0 ? -recipient - 1 : objects[recipient * OBJECT_WORDS + F_CONTROLLER];
    // A pending edge carries -(source assignment total + 1). No priority
    // or characteristic change can occur before this request is answered.
    event[E_AMOUNT] = amount;
    event[E_TURN_STEP] = header[H_TURN_STEP];
    event[E_TURN] = header[H_TURN];
    event[E_GROUP] = header[H_BOUNDARY_GROUP];
}

// Pending packets reuse the event buffer, but are not published as occurrences.
// No priority or rule changes may happen while the allocation request is pending.
__device__ bool prepare_combat_damage(int *header, int *objects, int *stats, int *effects,
    const int *combat, int *events, int slots, const int *subscriptions,
    const PublicCardTypesView &definitions) {
    if (!recalculate_stats(
            header, objects, stats, effects, slots, subscriptions, false, definitions)) {
        return false;
    }
    int count = 0;
    bool choice = false;
    for (int slot = 1; slot < slots; ++slot) {
        int recipient =
            damage_recipient(effects, header, objects, stats, combat, slot, slots, subscriptions);
        if (header[H_MODE] == M_ERROR) {
            return false;
        }
        if (recipient == DAMAGE_RECIPIENT_SPLIT) {
            choice = true;
            for (int other = 1; other < slots; ++other) {
                count += combat[other * COMBAT_WORDS + CB_BLOCKING] == slot &&
                         combat_participant(header, objects, combat, other, slots) == 2;
            }
            count += trample_defender_option(
                effects, header, objects, stats, combat, slot, slots, subscriptions);
        } else {
            count += recipient != 0;
        }
        if (header[H_MODE] == M_ERROR) {
            return false;
        }
    }
    if (count > EVENTS || (choice && header[H_DAMAGE_REQUEST_ID] == 2147483647)) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    int index = 0;
    for (int slot = 1; slot < slots; ++slot) {
        int recipient =
            damage_recipient(effects, header, objects, stats, combat, slot, slots, subscriptions);
        if (recipient == DAMAGE_RECIPIENT_SPLIT) {
            for (int other = 1; other < slots; ++other) {
                if (combat[other * COMBAT_WORDS + CB_BLOCKING] == slot &&
                    combat_participant(header, objects, combat, other, slots) == 2) {
                    damage_packet(events + index++ * EVENT_WORDS, header, objects, combat, slot,
                        other,
                        encode_pending_assignment_total(
                            header, combat_assignment_amount(effects, header, objects, stats,
                                        subscriptions, slot, slots)));
                }
            }
            if (trample_defender_option(
                    effects, header, objects, stats, combat, slot, slots, subscriptions)) {
                damage_packet(events + index++ * EVENT_WORDS, header, objects, combat, slot,
                    damage_defender(header, combat + slot * COMBAT_WORDS),
                    encode_pending_assignment_total(
                        header, combat_assignment_amount(
                                    effects, header, objects, stats, subscriptions, slot, slots)));
            }
        } else if (recipient) {
            damage_packet(events + index++ * EVENT_WORDS, header, objects, combat, slot, recipient,
                combat_assignment_amount(
                    effects, header, objects, stats, subscriptions, slot, slots));
        }
    }
    header[H_DAMAGE_PACKET_COUNT] = count;
    header[H_EVENT_COUNT] = 0;
    if (choice) {
        ++header[H_DAMAGE_REQUEST_ID];
        header[H_MODE] = M_DAMAGE_ASSIGNMENT;
        return false;
    }
    return true;
}

// Only positive, fully validated damage packets reach these result helpers.
__device__ bool packet_has_lifelink(const int *event, const int *stats) {
    return (stats[event[E_SUBJECT] * STAT_WORDS + STAT_KEYWORDS] & KW_LIFELINK) != 0;
}

__device__ bool earlier_damage_source(const int *events, int packet) {
    const int *event = events + packet * EVENT_WORDS;
    for (int earlier = 0; earlier < packet; ++earlier) {
        const int *other = events + earlier * EVENT_WORDS;
        if (other[E_SUBJECT] == event[E_SUBJECT] && other[E_INCARNATION] == event[E_INCARNATION]) {
            return true;
        }
    }
    return false;
}

__device__ long long source_damage_total(const int *events, int count, int packet) {
    const int *event = events + packet * EVENT_WORDS;
    long long amount = 0;
    for (int index = 0; index < count; ++index) {
        const int *other = events + index * EVENT_WORDS;
        if (other[E_SUBJECT] == event[E_SUBJECT] && other[E_INCARNATION] == event[E_INCARNATION]) {
            amount += other[E_AMOUNT];
        }
    }
    return amount;
}

// Simultaneous lifelink can offset incoming damage before any SBA (CR 120.3f).
__device__ long long combat_life_change(
    const int *events, const int *stats, int count, int player, bool &affected) {
    long long change = 0;
    affected = false;
    for (int packet = 0; packet < count; ++packet) {
        const int *event = events + packet * EVENT_WORDS;
        if (event[E_KIND] == EV_COMBAT_DAMAGE_PLAYER && event[E_PLAYER] == player) {
            change -= event[E_AMOUNT];
            affected = true;
        }
        if (packet_has_lifelink(event, stats) && event[E_CONTROLLER] == player) {
            change += event[E_AMOUNT];
            affected = true;
        }
    }
    return change;
}

__device__ void combat_damage(int *header, int *objects, int *stats, int *effects, int *combat,
    int *events, int slots, int *logs, bool tracing, const int *subscriptions,
    const PublicCardTypesView &definitions) {
    refresh_combat_membership(
        header, objects, combat, slots, {definitions.rows, definitions.count});
    if (header[H_MODE] == M_ERROR) {
        return;
    }
    if (!header[H_DAMAGE_READY] && !prepare_combat_damage(header, objects, stats, effects, combat,
                                       events, slots, subscriptions, definitions)) {
        return;
    }
    int count = header[H_DAMAGE_PACKET_COUNT];
    int positive = 0;
    for (int packet = 0; packet < count; ++packet) {
        const int *event = events + packet * EVENT_WORDS;
        if (event[E_AMOUNT] > 0) {
            if (positive != packet) {
                for (int word = 0; word < EVENT_WORDS; ++word) {
                    events[positive * EVENT_WORDS + word] = event[word];
                }
            }
            ++positive;
        }
    }
    count = positive;
    // Preflight every result and occurrence before changing world state.
    int gain_count = 0;
    long long positive_gains[PLAYER_COUNT] = {};
    for (int packet = 0; packet < count; ++packet) {
        const int *event = events + packet * EVENT_WORDS;
        if (!packet_has_lifelink(event, stats) || earlier_damage_source(events, packet)) {
            continue;
        }
        if (event[E_CONTROLLER] < 0 || event[E_CONTROLLER] >= PLAYER_COUNT) {
            fail(header, ERR_UNKNOWN);
            return;
        }
        if (source_damage_total(events, count, packet) > 2147483647LL) {
            fail(header, ERR_CAPACITY);
            return;
        }
        ++gain_count;
        positive_gains[event[E_CONTROLLER]] += source_damage_total(events, count, packet);
    }
    int counter_count = 0;
    for (int packet = 0; packet < count; ++packet) {
        const int *event = events + packet * EVENT_WORDS;
        if (event[E_KIND] != EV_COMBAT_DAMAGE_PLANESWALKER) {
            continue;
        }
        int recipient = event[E_RECIPIENT];
        int loyalty = objects[recipient * OBJECT_WORDS + F_LOYALTY];
        if (loyalty < 0) {
            fail(header, ERR_UNKNOWN);
            return;
        }
        bool first = true;
        for (int previous = 0; previous < packet; ++previous) {
            const int *earlier = events + previous * EVENT_WORDS;
            first &= earlier[E_KIND] != EV_COMBAT_DAMAGE_PLANESWALKER ||
                     earlier[E_RECIPIENT] != recipient;
        }
        counter_count += first && loyalty > 0;
    }
    if (count + gain_count + counter_count > EVENTS) {
        fail(header, ERR_CAPACITY);
        return;
    }
    if (tracing && count + gain_count > TRACES - header[H_TRACE_COUNT]) {
        fail(header, ERR_CAPACITY);
        return;
    }
    for (int player = 0; player < PLAYER_COUNT; ++player) {
        if (!preflight_life_gain(header, player, positive_gains[player])) {
            return;
        }
        bool affected;
        long long change = combat_life_change(events, stats, count, player, affected);
        if (!affected) {
            continue;
        }
        // Validate the simultaneous total before mutation. Nonpositive totals
        // commit with the complete damage/lifelink group; ordinary player-loss
        // SBAs already own the resulting game outcome (CR 704.5a).
        life_after_change(header, player, change);
        if (header[H_MODE] == M_ERROR) {
            return;
        }
    }
    for (int packet = 0; packet < count; ++packet) {
        const int *event = events + packet * EVENT_WORDS;
        int recipient = event[E_RECIPIENT];
        long long amount = 0;
        for (int other = 0; other < count; ++other) {
            const int *candidate = events + other * EVENT_WORDS;
            if (candidate[E_KIND] == event[E_KIND] &&
                (recipient ? candidate[E_RECIPIENT] == recipient
                           : candidate[E_PLAYER] == event[E_PLAYER])) {
                amount += candidate[E_AMOUNT];
            }
        }
        if (event[E_KIND] == EV_COMBAT_DAMAGE_CREATURE) {
            int previous = objects[recipient * OBJECT_WORDS + F_DAMAGE];
            if (previous < 0) {
                fail(header, ERR_UNKNOWN);
                return;
            }
            if (previous + amount > 2147483647LL) {
                fail(header, ERR_CAPACITY);
                return;
            }
        }
    }
    int published = count;
    for (int player = 0; player < PLAYER_COUNT; ++player) {
        header[H_LIFE_GAINED0 + player] += (int)positive_gains[player];
    }
    for (int packet = 0; packet < count; ++packet) {
        const int *event = events + packet * EVENT_WORDS;
        if (event[E_KIND] != EV_COMBAT_DAMAGE_PLANESWALKER) {
            continue;
        }
        int recipient = event[E_RECIPIENT];
        bool first = true;
        long long total = 0;
        for (int other = 0; other < count; ++other) {
            const int *candidate = events + other * EVENT_WORDS;
            if (candidate[E_KIND] == EV_COMBAT_DAMAGE_PLANESWALKER &&
                candidate[E_RECIPIENT] == recipient) {
                first &= other >= packet;
                total += candidate[E_AMOUNT];
            }
        }
        int loyalty = objects[recipient * OBJECT_WORDS + F_LOYALTY];
        if (first && loyalty) {
            int removed = total < loyalty ? (int)total : loyalty;
            loyalty_change_event(
                events + published++ * EVENT_WORDS, header, objects, recipient, -removed, -1);
        }
    }
    for (int player = 0; player < PLAYER_COUNT; ++player) {
        bool affected;
        long long change = combat_life_change(events, stats, count, player, affected);
        if (affected) {
            apply_life_change(header, player, change);
        }
    }
    for (int packet = 0; packet < count; ++packet) {
        const int *event = events + packet * EVENT_WORDS;
        int recipient = event[E_RECIPIENT], amount = event[E_AMOUNT];
        // Only committed positive combat packets establish this lifetime fact.
        // Every recipient kind and attacking/blocking source follows this path.
        stats[event[E_SUBJECT] * STAT_WORDS + STAT_LIFETIME_COMBAT_DAMAGE] = 1;
        if (event[E_KIND] == EV_COMBAT_DAMAGE_PLANESWALKER) {
            int &loyalty = objects[recipient * OBJECT_WORDS + F_LOYALTY];
            loyalty -= amount < loyalty ? amount : loyalty;
            trace(header, logs, T_PLANESWALKER_DAMAGE, event[E_SUBJECT], event[E_INCARNATION], 0,
                amount, recipient, header[H_BOUNDARY_GROUP], tracing);
        } else if (recipient) {
            objects[recipient * OBJECT_WORDS + F_DAMAGE] += amount;
            // Capture the damage-time property before source removal or later
            // characteristic changes. CR 702.2b is consumed at the next SBA.
            if (stats[event[E_SUBJECT] * STAT_WORDS + STAT_KEYWORDS] & KW_DEATHTOUCH) {
                stats[recipient * STAT_WORDS + STAT_DEATHTOUCH_DAMAGE] = 1;
            }
            trace(header, logs, T_CREATURE_DAMAGE, event[E_SUBJECT], event[E_INCARNATION], 0,
                amount, recipient, header[H_BOUNDARY_GROUP], tracing);
        } else {
            trace(header, logs, T_DAMAGE, event[E_SUBJECT], event[E_INCARNATION], 0, amount,
                event[E_PLAYER], header[H_BOUNDARY_GROUP], tracing);
        }
    }
    for (int packet = 0; packet < count; ++packet) {
        const int *event = events + packet * EVENT_WORDS;
        if (!packet_has_lifelink(event, stats) || earlier_damage_source(events, packet)) {
            continue;
        }
        int amount = (int)source_damage_total(events, count, packet);
        int source = event[E_SUBJECT], incarnation = event[E_INCARNATION];
        int player = event[E_CONTROLLER];
        life_gain_event(
            events + published++ * EVENT_WORDS, header, source, incarnation, player, 1, amount);
        trace(header, logs, T_LIFE_GAIN, source, incarnation, 0, amount, player,
            header[H_BOUNDARY_GROUP], tracing);
    }
    header[H_DAMAGE_READY] = 0;
    header[H_DAMAGE_PACKET_COUNT] = 0;
    header[H_EVENT_COUNT] = published;
    header[H_EVENT] = 0;
    header[H_SCAN] = 0;
    header[H_PRIORITY] = header[H_ACTIVE];
    header[H_PASSES] = 0;
    if (header[H_MODE] != M_ERROR) {
        header[H_CONTINUATION] = CONT_PLACE_TRIGGERS;
        header[H_MODE] = count ? M_MATCH : M_STABILIZE;
    }
}
