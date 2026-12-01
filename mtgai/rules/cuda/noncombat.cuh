// This private consumer reads world damage history; unrelated PT/threshold
// services retain the original shared ContinuousRulesView and interface.
__device__ int current_keyword_mask(const int *stats, const int *effects, int slot, int incarnation,
    const ContinuousRulesView &view, const int *noncombat_damage_received);

__device__ bool effect_damage_opponent(const EffectState &state, int amount) {
    int controller = effect_frame(state)[FR_CONTROLLER];
    if (controller < 0 || controller >= PLAYER_COUNT) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    return effect_damage_players(state, amount, 1 << (1 - controller));
}

__device__ bool effect_damage_each_player(const EffectState &state, int amount) {
    return effect_damage_players(state, amount, (1 << PLAYER_COUNT) - 1);
}

__device__ bool effect_gain_controller(const EffectState &state, int amount) {
    int *header = state.header;
    const int *frame = effect_frame(state);
    if (amount < 0) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    if (!amount) {
        return true;
    }
    int creature;
    if (!read_source_information(*state.actions->source_info, frame[FR_SOURCE],
            frame[FR_INCARNATION], state.slots, F_CREATURE, creature)) {
        return false;
    }
    long long total = life_after_change(header, frame[FR_CONTROLLER], amount);
    if (header[H_MODE] == M_ERROR || !preflight_life_gain(header, frame[FR_CONTROLLER], amount)) {
        return false;
    }
    if (state.tracing && header[H_TRACE_COUNT] >= TRACES) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    begin_turn_events(header, CONT_RESOLVE_EFFECT);
    header[H_LIFE0 + frame[FR_CONTROLLER]] = (int)total;
    header[H_LIFE_GAINED0 + frame[FR_CONTROLLER]] += amount;
    life_gain_event(state.events + header[H_EVENT_COUNT]++ * EVENT_WORDS, header, frame[FR_SOURCE],
        frame[FR_INCARNATION], frame[FR_CONTROLLER], creature, amount);
    trace(header, state.logs, T_LIFE_GAIN, frame[FR_SOURCE], frame[FR_INCARNATION],
        frame[FR_INSTANCE], amount, frame[FR_CONTROLLER], header[H_BOUNDARY_GROUP], state.tracing);
    header[H_MODE] = M_MATCH;
    return true;
}

// A positive ordinary noncombat packet carries source characteristics captured
// before any packet is applied. The bounded group preflights every recipient and
// combined life total before committing damage, counters or event records.
struct NoncombatPacket {
    int source;
    int incarnation;
    int controller;
    int creature;
    int keywords;
    int target;
    int target_incarnation;
    int amount;
};

// CR 614.5: each applicable live additive ability modifies one positive packet
// once. Source controller is current/LKI, captured by the packet producer; the
// recipient and replacement source use their actual current controllers.
__device__ bool replaced_noncombat_amount(const EffectState &state, int source_controller,
    int recipient_controller, int requested, int &amount) {
    amount = requested;
    if (!requested || source_controller == recipient_controller) {
        return true;
    }
    long long total = requested;
    const ActionState &actions = *state.actions;
    for (int index = 0; index < state.header[H_SUBSCRIPTION_COUNT]; ++index) {
        const int *rule = actions.subscriptions + index * SUB_WORDS;
        if (rule[SUB_STATIC_RULE] != STATIC_CONTROLLER_NONCOMBAT_OPPONENT_DAMAGE_BONUS ||
            !rule[SUB_ACTIVE] || !rule[SUB_ENABLED] ||
            !live_source(state.objects, rule[SUB_SOURCE], rule[SUB_INCARNATION], state.slots)) {
            continue;
        }
        const int *source = state.objects + rule[SUB_SOURCE] * OBJECT_WORDS;
        if (source[F_DEFINITION] != rule[SUB_DEFINITION] ||
            ability_loss_timestamp(state.effects, state.objects, actions.subscriptions,
                state.header[H_SUBSCRIPTION_COUNT], rule[SUB_SOURCE], state.slots)) {
            continue;
        }
        if (source[F_CONTROLLER] < 0 || source[F_CONTROLLER] >= PLAYER_COUNT) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
        if (source[F_CONTROLLER] != source_controller) {
            continue;
        }
        if (rule[SUB_STATIC_VALUE] <= 0) {
            fail(state.header, ERR_PROGRAM);
            return false;
        }
        total += rule[SUB_STATIC_VALUE];
        if (total > 2147483647LL) {
            fail(state.header, ERR_CAPACITY);
            return false;
        }
    }
    amount = int(total);
    return true;
}

// Keep life-gain publication identical across the existing packet profiles.
__device__ void publish_noncombat_gain(
    const EffectState &state, const NoncombatPacket &packet, int amount) {
    int *header = state.header;
    life_gain_event(state.events + header[H_EVENT_COUNT]++ * EVENT_WORDS, header, packet.source,
        packet.incarnation, packet.controller, packet.creature, amount);
    trace(header, state.logs, T_LIFE_GAIN, packet.source, packet.incarnation,
        effect_frame(state)[FR_INSTANCE], amount, packet.controller, header[H_BOUNDARY_GROUP],
        state.tracing);
}

struct NoncombatResult {
    int actual;
    int excess;
};

__device__ bool apply_noncombat_packets(const EffectState &state, const NoncombatPacket *packets,
    int count, bool player_group_profile = false, NoncombatResult *result = nullptr) {
    int *header = state.header;
    if (count < 1 || count > EVENTS) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    if (result && count != 1) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    NoncombatResult outcome = {};
    int amounts[EVENTS] = {};
    long long marked[EVENTS] = {};
    int loyalty[EVENTS] = {};
    int players[EVENTS];
    bool creatures[EVENTS] = {};
    bool walkers[EVENTS] = {};
    long long changes[PLAYER_COUNT] = {0, 0};
    bool affected[PLAYER_COUNT] = {false, false};
    int gains[EVENTS] = {};
    int occurrences = 0;
    for (int i = 0; i < count; ++i) {
        players[i] = -1;
    }
    for (int i = 0; i < count; ++i) {
        const NoncombatPacket &packet = packets[i];
        if (packet.amount < 0 || packet.controller < 0 || packet.controller >= PLAYER_COUNT ||
            packet.creature < 0 || packet.creature > 1 || packet.keywords < 0 ||
            (packet.keywords & ~KEYWORD_MASK)) {
            fail(header, ERR_UNKNOWN);
            return false;
        }
        if (!packet.amount) {
            continue;
        }
        int player = target_player(packet.target);
        players[i] = player;
        if (player < 0) {
            if (!live_source(
                    state.objects, packet.target, packet.target_incarnation, state.slots)) {
                fail(header, ERR_STALE);
                return false;
            }
            const int *object = state.objects + packet.target * OBJECT_WORDS;
            const int *stats = state.stats + packet.target * STAT_WORDS;
            if (stats[STAT_INCARNATION] != object[F_INCARNATION] || stats[STAT_TYPES] < 0 ||
                object[F_CREATURE] < 0 || object[F_CONTROLLER] < 0 ||
                object[F_CONTROLLER] >= PLAYER_COUNT) {
                fail(header, ERR_UNKNOWN);
                return false;
            }
            if (stats[STAT_TYPES] & TYPE_BATTLE) {
                fail(header, ERR_UNSUPPORTED);
                return false;
            }
            if (!replaced_noncombat_amount(
                    state, packet.controller, object[F_CONTROLLER], packet.amount, amounts[i])) {
                return false;
            }
            creatures[i] = object[F_CREATURE] == 1;
            walkers[i] = (stats[STAT_TYPES] & TYPE_PLANESWALKER) != 0;
            if (!creatures[i] && !walkers[i]) {
                fail(header, ERR_PROGRAM);
                return false;
            }
            if (creatures[i]) {
                if (object[F_DAMAGE] < 0) {
                    fail(header, ERR_UNKNOWN);
                    return false;
                }
                marked[i] = (long long)object[F_DAMAGE] + amounts[i];
                if (marked[i] > 2147483647) {
                    fail(header, ERR_CAPACITY);
                    return false;
                }
            }
            if (walkers[i]) {
                if (object[F_LOYALTY] < 0) {
                    fail(header, ERR_UNKNOWN);
                    return false;
                }
                loyalty[i] = min(amounts[i], object[F_LOYALTY]);
            }
            if (result) {
                // CR120.10 measures damage actually dealt against pre-damage
                // lethal damage/loyalty. Deathtouch does not change120.6's
                // toughness threshold (unlike excess-redirection CR120.4a).
                // Indestructibility affects SBA destruction, not this amount.
                long long threshold = 2147483647LL;
                if (creatures[i]) {
                    if (!current_toughness_known(stats)) {
                        fail(header, ERR_UNKNOWN);
                        return false;
                    }
                    const ContinuousRulesView rules = {state.effects, state.objects,
                        state.actions->subscriptions, header[H_SUBSCRIPTION_COUNT], state.slots,
                        state.stats, header[H_ACTIVE],
                        {state.actions->definitions, state.actions->definition_count,
                            state.actions->colors, state.actions->search_definitions,
                            state.actions->search_definition_count}};
                    long long power = 0, toughness = 0;
                    if (!current_power_toughness(header, state.objects, stats, state.effects,
                            packet.target, rules, power, toughness)) {
                        return false;
                    }
                    threshold = toughness - object[F_DAMAGE];
                    threshold = threshold > 0 ? threshold : 0;
                }
                if (walkers[i]) {
                    threshold = threshold < object[F_LOYALTY] ? threshold : object[F_LOYALTY];
                }
                outcome.actual = amounts[i];
                outcome.excess = amounts[i] > threshold ? int(amounts[i] - threshold) : 0;
            }
            for (int previous = 0; previous < i; ++previous) {
                if (packets[previous].amount && packets[previous].target == packet.target) {
                    // A simultaneous group requires distinct physical recipients.
                    fail(header, ERR_PROGRAM);
                    return false;
                }
            }
        } else {
            if (!replaced_noncombat_amount(
                    state, packet.controller, player, packet.amount, amounts[i])) {
                return false;
            }
            changes[player] -= amounts[i];
            affected[player] = true;
        }
        bool lifelink = (packet.keywords & KW_LIFELINK) != 0;
        if (lifelink) {
            changes[packet.controller] += amounts[i];
            affected[packet.controller] = true;
            int occurrence = i;
            for (int previous = 0; previous < i; ++previous) {
                const NoncombatPacket &earlier = packets[previous];
                if (earlier.amount && earlier.source == packet.source &&
                    earlier.incarnation == packet.incarnation &&
                    earlier.controller == packet.controller && (earlier.keywords & KW_LIFELINK)) {
                    occurrence = previous;
                    break;
                }
            }
            if (gains[occurrence] > 2147483647 - amounts[i]) {
                fail(header, ERR_CAPACITY);
                return false;
            }
            gains[occurrence] += amounts[i];
            occurrences += occurrence == i;
        }
        occurrences += 1 + (loyalty[i] > 0);
    }
    if (!occurrences) {
        if (result) {
            *result = outcome;
        }
        return true;
    }
    if (occurrences > EVENTS) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    int trace_rows = 0;
    for (int i = 0; i < count; ++i) {
        trace_rows += int(packets[i].amount > 0) + int(gains[i] > 0);
    }
    if (state.tracing && trace_rows > TRACES - header[H_TRACE_COUNT]) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    long long positive_gains[PLAYER_COUNT] = {};
    for (int i = 0; i < count; ++i) {
        positive_gains[packets[i].controller] += gains[i];
    }
    long long life[PLAYER_COUNT];
    for (int p = 0; p < PLAYER_COUNT; ++p) {
        life[p] = affected[p] ? life_after_change(header, p, changes[p]) : 0;
        if (!preflight_life_gain(header, p, positive_gains[p])) {
            return false;
        }
    }
    if (header[H_MODE] == M_ERROR) {
        return false;
    }
    begin_turn_events(header, CONT_RESOLVE_EFFECT);
    for (int p = 0; p < PLAYER_COUNT; ++p) {
        header[H_LIFE_GAINED0 + p] += (int)positive_gains[p];
        if (affected[p]) {
            header[H_LIFE0 + p] = (int)life[p];
        }
    }
    // World history records actual recipient damage, independent of source
    // control, card visibility and every permanent's lifetime (CR 120/602.1b).
    for (int i = 0; i < count; ++i) {
        if (players[i] >= 0 && amounts[i] > 0) {
            header[H_NONCOMBAT_DAMAGE_RECEIVED0 + players[i]] = 1;
        }
    }
    // Complete all world writes before publishing either damage occurrence.
    for (int i = 0; i < count; ++i) {
        const NoncombatPacket &packet = packets[i];
        if (!packet.amount || players[i] >= 0) {
            continue;
        }
        int *object = state.objects + packet.target * OBJECT_WORDS;
        if (creatures[i]) {
            object[F_DAMAGE] = (int)marked[i];
            if (packet.keywords & KW_DEATHTOUCH) {
                state.stats[packet.target * STAT_WORDS + STAT_DEATHTOUCH_DAMAGE] = 1;
            }
        }
        if (walkers[i]) {
            object[F_LOYALTY] -= loyalty[i];
        }
    }
    for (int i = 0; i < count; ++i) {
        const NoncombatPacket &packet = packets[i];
        if (!packet.amount) {
            continue;
        }
        int player = players[i];
        turn_event(header, state.events,
            player >= 0 ? EV_NONCOMBAT_DAMAGE_PLAYER : EV_NONCOMBAT_DAMAGE_PERMANENT, packet.source,
            packet.incarnation, packet.controller, packet.creature);
        int *event = state.events + (header[H_EVENT_COUNT] - 1) * EVENT_WORDS;
        event[E_RECIPIENT] = player >= 0 ? -player - 1 : packet.target;
        event[E_RECIPIENT_INCARNATION] = packet.target_incarnation;
        event[E_PLAYER] =
            player >= 0 ? player : state.objects[packet.target * OBJECT_WORDS + F_CONTROLLER];
        event[E_AMOUNT] = amounts[i];
        // Preserve the existing published trace ABI: player-group instructions
        // name a player index; direct target instructions retain their target tag.
        int trace_recipient = player_group_profile && player >= 0 ? player : packet.target;
        trace(header, state.logs, T_NONCOMBAT_DAMAGE, packet.source, packet.incarnation,
            effect_frame(state)[FR_INSTANCE], amounts[i], trace_recipient, header[H_BOUNDARY_GROUP],
            state.tracing);
        if (loyalty[i]) {
            loyalty_change_event(state.events + header[H_EVENT_COUNT]++ * EVENT_WORDS, header,
                state.objects, packet.target, -loyalty[i], event[E_PLAYER]);
        }
        if (gains[i] && !player_group_profile) {
            publish_noncombat_gain(state, packet, gains[i]);
        }
    }
    if (player_group_profile) {
        // Historical player-group effects publish every damage occurrence before
        // the source's simultaneous life-gain occurrence in this same group.
        for (int i = 0; i < count; ++i) {
            if (gains[i]) {
                publish_noncombat_gain(state, packets[i], gains[i]);
            }
        }
    }
    if (result) {
        *result = outcome;
    }
    header[H_MODE] = M_MATCH;
    return true;
}

// Player groups use the same replacement/preflight/event commit as every other
// noncombat path. In particular lifelink sums the final, recipient-specific amounts.
__device__ bool damage_players_from(
    const EffectState &state, int amount, int recipients, int source, int incarnation) {
    if (amount < 0 || recipients <= 0 || (recipients & ~((1 << PLAYER_COUNT) - 1))) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    if (!amount) {
        return true;
    }
    NoncombatPacket basis;
    basis.source = source;
    basis.incarnation = incarnation;
    basis.amount = amount;
    basis.target_incarnation = 0;
    if (!read_source_information(*state.actions->source_info, basis.source, basis.incarnation,
            state.slots, F_CONTROLLER, basis.controller) ||
        !read_source_information(*state.actions->source_info, basis.source, basis.incarnation,
            state.slots, F_CREATURE, basis.creature) ||
        !read_source_information(*state.actions->source_info, basis.source, basis.incarnation,
            state.slots, OBJECT_WORDS + STAT_KEYWORDS, basis.keywords)) {
        return false;
    }
    NoncombatPacket packets[PLAYER_COUNT];
    int count = 0;
    for (int player = 0; player < PLAYER_COUNT; ++player) {
        if (recipients & (1 << player)) {
            packets[count] = basis;
            packets[count++].target = TARGET_SELECTION_PLAYER0 - player;
        }
    }
    return apply_noncombat_packets(state, packets, count, true);
}

// Legacy callers keep their resolving ability/spell as damage source.
__device__ bool effect_damage_players(const EffectState &state, int amount, int recipients) {
    const int *frame = effect_frame(state);
    return damage_players_from(state, amount, recipients, frame[FR_SOURCE], frame[FR_INCARNATION]);
}

// The occurrence object deals damage using current characteristics or exact LKI.
// Opponents belong to the captured trigger controller, independently of source control.
__device__ bool effect_damage_event_subject_opponents(const EffectState &state, int amount) {
    const int *frame = effect_frame(state);
    int controller = frame[FR_CONTROLLER];
    if (controller < 0 || controller >= PLAYER_COUNT) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    int recipients = ((1 << PLAYER_COUNT) - 1) & ~(1 << controller);
    return damage_players_from(
        state, amount, recipients, frame[FR_EVENT_SUBJECT], frame[FR_EVENT_SUBJECT_INCARNATION]);
}

// Target legality is checked once at resolution entry (CR 608.2b). Ordinary
// damage may use source LKI; fight below explicitly requires both live creatures.
__device__ bool effect_damage_target_role(const EffectState &state, int amount, int role) {
    if (amount < 0 || role < TARGET_ROLE_PRIMARY || role > TARGET_ROLE_ALL) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    if (!amount) {
        return true;
    }
    const int *frame = effect_frame(state);
    NoncombatPacket packets[2];
    int count = 0;
    for (int selected = 0; selected < 2; ++selected) {
        if (role != TARGET_ROLE_ALL && role != selected) {
            continue;
        }
        int target = frame[selected ? FR_SECONDARY_TARGET : FR_TARGET];
        if (target == TARGET_SELECTION_NONE || (selected && !frame[FR_SECONDARY_TARGET_FILTER])) {
            continue;
        }
        NoncombatPacket &packet = packets[count++];
        packet.source = frame[FR_SOURCE];
        packet.incarnation = frame[FR_INCARNATION];
        packet.target = target;
        packet.target_incarnation =
            frame[selected ? FR_SECONDARY_TARGET_INCARNATION : FR_TARGET_INCARNATION];
        packet.amount = amount;
        if (!read_source_information(*state.actions->source_info, packet.source, packet.incarnation,
                state.slots, F_CONTROLLER, packet.controller) ||
            !read_source_information(*state.actions->source_info, packet.source, packet.incarnation,
                state.slots, F_CREATURE, packet.creature) ||
            !read_source_information(*state.actions->source_info, packet.source, packet.incarnation,
                state.slots, OBJECT_WORDS + STAT_KEYWORDS, packet.keywords)) {
            return false;
        }
    }
    // One instruction is one simultaneous event: complete preflight, shared
    // source-LKI and one lifelink gain occurrence precede any world writes.
    return !count || apply_noncombat_packets(state, packets, count);
}

// Read the immutable cast/entry context, independent of the current source lifetime.
__device__ bool effect_damage_target_chosen_x(const EffectState &state, int role) {
    return effect_damage_target_role(state, effect_frame(state)[FR_CHOSEN_X], role);
}

// CR 701.14: current powers, simultaneous noncombat damage, and no LKI fighter.
// The caller can reuse this pair core for a future independently admitted spell.
__device__ bool fight_creature_pair(const EffectState &state, int first, int first_incarnation,
    int second, int second_incarnation) {
    if (!live_source(state.objects, first, first_incarnation, state.slots) ||
        !live_source(state.objects, second, second_incarnation, state.slots)) {
        return true;
    }
    int slots[2] = {first, second};
    int incarnations[2] = {first_incarnation, second_incarnation};
    NoncombatPacket packets[2];
    const ContinuousRulesView rules = {state.effects, state.objects, state.actions->subscriptions,
        state.header[H_SUBSCRIPTION_COUNT], state.slots, state.stats, state.header[H_ACTIVE],
        {state.actions->definitions, state.actions->definition_count, state.actions->colors,
            state.actions->search_definitions, state.actions->search_definition_count}};
    for (int i = 0; i < 2; ++i) {
        const int *object = state.objects + slots[i] * OBJECT_WORDS;
        if (object[F_CREATURE] == 0) {
            return true;
        }
        if (object[F_CREATURE] != 1) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
    }
    for (int i = 0; i < 2; ++i) {
        const int *object = state.objects + slots[i] * OBJECT_WORDS;
        const int *stats = state.stats + slots[i] * STAT_WORDS;
        if (stats[STAT_KNOWN] != 1 || !current_keywords_known(stats) ||
            stats[STAT_INCARNATION] != incarnations[i]) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
        long long power = 0, toughness = 0;
        if (!current_power_toughness(state.header, state.objects, stats, state.effects, slots[i],
                rules, power, toughness)) {
            return false;
        }
        int keywords = current_keyword_mask(stats, state.effects, slots[i], incarnations[i], rules,
            state.header + H_NONCOMBAT_DAMAGE_RECEIVED0);
        if (keywords < 0) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
        packets[i] = {slots[i], incarnations[i], object[F_CONTROLLER], 1, keywords, slots[1 - i],
            incarnations[1 - i], (int)(power > 0 ? power : 0)};
    }
    return apply_noncombat_packets(state, packets, 2);
}

__device__ bool effect_fight_source_target(const EffectState &state) {
    const int *frame = effect_frame(state);
    if (no_target_selected(frame)) {
        return true;
    }
    return fight_creature_pair(state, frame[FR_SOURCE], frame[FR_INCARNATION], frame[FR_TARGET],
        frame[FR_TARGET_INCARNATION]);
}

__device__ bool effect_damage_target(const EffectState &state, int amount) {
    return effect_damage_target_role(state, amount, 0);
}

// CR 701.14b: either missing/illegal selected fighter prevents both packets.
__device__ bool effect_fight_targets(const EffectState &state) {
    const int *frame = effect_frame(state);
    if (frame[FR_TARGET] == TARGET_SELECTION_NONE ||
        frame[FR_SECONDARY_TARGET] == TARGET_SELECTION_NONE) {
        return true;
    }
    return fight_creature_pair(state, frame[FR_TARGET], frame[FR_TARGET_INCARNATION],
        frame[FR_SECONDARY_TARGET], frame[FR_SECONDARY_TARGET_INCARNATION]);
}

// Untargeted sweep: determine all current recipients before the atomic packet commit.
// Creature/planeswalker dual types occupy one physical slot and receive one packet.
__device__ bool damage_permanent_sweep(const EffectState &state, int amount, int types,
    bool opponent_only, bool exclude_controller_tokens) {
    const int *frame = effect_frame(state);
    int controller = frame[FR_CONTROLLER];
    if (amount < 0 || controller < 0 || controller >= PLAYER_COUNT) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    NoncombatPacket basis;
    basis.source = frame[FR_SOURCE];
    basis.incarnation = frame[FR_INCARNATION];
    basis.amount = amount;
    if (!read_source_information(*state.actions->source_info, basis.source, basis.incarnation,
            state.slots, F_CONTROLLER, basis.controller) ||
        !read_source_information(*state.actions->source_info, basis.source, basis.incarnation,
            state.slots, F_CREATURE, basis.creature) ||
        !read_source_information(*state.actions->source_info, basis.source, basis.incarnation,
            state.slots, OBJECT_WORDS + STAT_KEYWORDS, basis.keywords)) {
        return false;
    }
    NoncombatPacket packets[EVENTS];
    int count = 0;
    for (int slot = 1; slot < state.slots; ++slot) {
        const int *object = state.objects + slot * OBJECT_WORDS;
        if (object[F_ZONE] != Z_BATTLEFIELD) {
            continue;
        }
        if (object[F_CONTROLLER] < 0 || object[F_CONTROLLER] >= PLAYER_COUNT) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
        if (opponent_only && object[F_CONTROLLER] == controller) {
            continue;
        }
        const int *stats = state.stats + slot * STAT_WORDS;
        if (stats[STAT_INCARNATION] != object[F_INCARNATION] || stats[STAT_TYPES] < 0) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
        if (!(stats[STAT_TYPES] & types)) {
            continue;
        }
        if (exclude_controller_tokens && object[F_CONTROLLER] == controller) {
            if (object[F_TOKEN] < 0) {
                fail(state.header, ERR_UNKNOWN);
                return false;
            }
            if (object[F_TOKEN]) {
                continue;
            }
        }
        if (count == EVENTS) {
            fail(state.header, ERR_CAPACITY);
            return false;
        }
        packets[count] = basis;
        packets[count].target = slot;
        packets[count].target_incarnation = object[F_INCARNATION];
        ++count;
    }
    return !count || apply_noncombat_packets(state, packets, count);
}

__device__ bool effect_damage_opposing_creatures_planeswalkers(
    const EffectState &state, int amount) {
    return damage_permanent_sweep(state, amount, TYPE_CREATURE | TYPE_PLANESWALKER, true, false);
}

// CR608.2h/120: determine the current, untargeted recipient set, then deal all
// packets simultaneously. Only the resolving controller's tokens are exempt.
__device__ bool effect_damage_creatures_except_controller_tokens(
    const EffectState &state, int amount) {
    return damage_permanent_sweep(state, amount, TYPE_CREATURE, false, true);
}

// Placement's captured physical owner is independent of current controller/caster.
__device__ bool effect_damage_top_placement_owner(const EffectState &state, int amount) {
    const int *frame = effect_frame(state);
    int result = frame[FR_LIBRARY_PLACEMENT_RESULT];
    if (result < -PLAYER_COUNT || result > PLAYER_COUNT || amount < 0) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    if (result <= 0 || !amount) {
        return true;
    }
    NoncombatPacket packet;
    packet.source = frame[FR_SOURCE];
    packet.incarnation = frame[FR_INCARNATION];
    packet.target = -result - 1;
    packet.target_incarnation = 0;
    packet.amount = amount;
    if (!read_source_information(*state.actions->source_info, packet.source, packet.incarnation,
            state.slots, F_CONTROLLER, packet.controller) ||
        !read_source_information(*state.actions->source_info, packet.source, packet.incarnation,
            state.slots, F_CREATURE, packet.creature) ||
        !read_source_information(*state.actions->source_info, packet.source, packet.incarnation,
            state.slots, OBJECT_WORDS + STAT_KEYWORDS, packet.keywords)) {
        return false;
    }
    return apply_noncombat_packets(state, &packet, 1);
}

// CR 608.2b: an illegal selected source supplies no information. It is a target,
// so 608.2h's ordinary source LKI rule cannot rescue it. Damage is one-way.
__device__ inline bool selected_permanent_damage(
    const EffectState &state, int loyalty, bool reverse_roles) {
    const int *frame = effect_frame(state);
    if (loyalty != 0 && loyalty != 1) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    int source = frame[reverse_roles ? FR_SECONDARY_TARGET : FR_TARGET];
    int target = frame[reverse_roles ? FR_TARGET : FR_SECONDARY_TARGET];
    int source_lifetime =
        frame[reverse_roles ? FR_SECONDARY_TARGET_INCARNATION : FR_TARGET_INCARNATION];
    int target_lifetime =
        frame[reverse_roles ? FR_TARGET_INCARNATION : FR_SECONDARY_TARGET_INCARNATION];
    if (source == TARGET_SELECTION_NONE || target == TARGET_SELECTION_NONE) {
        return true;
    }
    if (!live_source(state.objects, source, source_lifetime, state.slots) ||
        !live_source(state.objects, target, target_lifetime, state.slots)) {
        return true;
    }
    const int *object = state.objects + source * OBJECT_WORDS;
    const int *stats = state.stats + source * STAT_WORDS;
    const ContinuousRulesView rules = {state.effects, state.objects, state.actions->subscriptions,
        state.header[H_SUBSCRIPTION_COUNT], state.slots, state.stats, state.header[H_ACTIVE],
        {state.actions->definitions, state.actions->definition_count, state.actions->colors,
            state.actions->search_definitions, state.actions->search_definition_count}};
    if (stats[STAT_INCARNATION] != source_lifetime || !current_keywords_known(stats) ||
        object[F_CREATURE] < 0 || (!loyalty && !current_power_known(stats))) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    long long amount = object[F_LOYALTY], toughness = 0;
    if (loyalty) {
        if (amount < 0) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
    } else if (!current_power_toughness(state.header, state.objects, stats, state.effects, source,
                   rules, amount, toughness)) {
        return false;
    }
    int keywords = current_keyword_mask(stats, state.effects, source, source_lifetime, rules,
        state.header + H_NONCOMBAT_DAMAGE_RECEIVED0);
    if (keywords < 0) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    NoncombatPacket packet = {source, source_lifetime, object[F_CONTROLLER], object[F_CREATURE],
        keywords, target, target_lifetime, int(amount > 0 ? amount : 0)};
    return apply_noncombat_packets(state, &packet, 1);
}

enum { SELECTED_DAMAGE_REVERSE_ROLES = 1, SELECTED_DAMAGE_RECIPIENT_ABILITY_LOSS = 2 };

// Options are composable: bit 0 reverses the printed source/recipient roles;
// bit 1 removes the recipient's abilities until cleanup before reading damage.
// A staged effect is visible to all live queries but is rolled back if packet
// preflight refuses unknown facts or capacity. No SBA/priority intervenes.
__device__ bool effect_selected_permanent_damage(
    const EffectState &state, int loyalty, int options) {
    if (options < 0 ||
        (options & ~(SELECTED_DAMAGE_REVERSE_ROLES | SELECTED_DAMAGE_RECIPIENT_ABILITY_LOSS)) ||
        (loyalty != 0 && loyalty != 1)) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    bool reverse_roles = options & SELECTED_DAMAGE_REVERSE_ROLES;
    const int *frame = effect_frame(state);
    int target = frame[reverse_roles ? FR_TARGET : FR_SECONDARY_TARGET];
    int lifetime = frame[reverse_roles ? FR_TARGET_INCARNATION : FR_SECONDARY_TARGET_INCARNATION];
    if (!(options & SELECTED_DAMAGE_RECIPIENT_ABILITY_LOSS) || target == TARGET_SELECTION_NONE ||
        !live_source(state.objects, target, lifetime, state.slots)) {
        return selected_permanent_damage(state, loyalty, reverse_roles);
    }
    int index = 0;
    while (index < EFFECTS && state.effects[index * EFFECT_WORDS + FX_ACTIVE]) {
        ++index;
    }
    if (index == EFFECTS) {
        fail(state.header, ERR_CAPACITY);
        return false;
    }
    if (!can_allocate_timestamps(state.header, 1)) {
        return false;
    }
    int saved[EFFECT_WORDS];
    int *effect = state.effects + index * EFFECT_WORDS;
    for (int word = 0; word < EFFECT_WORDS; ++word) {
        saved[word] = effect[word];
    }
    int timestamp = state.header[H_EFFECT_TIMESTAMP];
    if (!write_until_end_effect(
            state.header, state.effects, target, lifetime, FX_KIND_ABILITY_LOSS, 0, 0, 0)) {
        return false;
    }
    if (!selected_permanent_damage(state, loyalty, reverse_roles)) {
        for (int word = 0; word < EFFECT_WORDS; ++word) {
            effect[word] = saved[word];
        }
        state.header[H_EFFECT_TIMESTAMP] = timestamp;
        return false;
    }
    return true;
}

// CR608.2h: this is a nontargeted reference to the event creature's controller.
// The exact departed lifetime remains distinct from a returned physical card.
__device__ bool effect_damage_event_subject_controller(const EffectState &state, int amount) {
    const int *frame = effect_frame(state);
    int controller = -1;
    if (!read_source_information(*state.actions->source_info, frame[FR_EVENT_SUBJECT],
            frame[FR_EVENT_SUBJECT_INCARNATION], state.slots, F_CONTROLLER, controller)) {
        return false;
    }
    if (controller < 0 || controller >= PLAYER_COUNT) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    return effect_damage_players(state, amount, 1 << controller);
}

// Retained frame output is committed only after the packet's complete atomic
// preflight and world writes. Advancing PC before matching prevents replay.
__device__ bool effect_damage_target_result(const EffectState &state, int amount) {
    int *frame = effect_frame(state);
    frame[FR_DAMAGE_RESULT_READY] = 0;
    frame[FR_DAMAGE_RESULT_ACTUAL] = 0;
    frame[FR_DAMAGE_RESULT_EXCESS] = 0;
    if (amount < 0) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    NoncombatResult result = {};
    if (amount && frame[FR_TARGET] != TARGET_SELECTION_NONE) {
        NoncombatPacket packet = {frame[FR_SOURCE], frame[FR_INCARNATION], 0, 0, 0,
            frame[FR_TARGET], frame[FR_TARGET_INCARNATION], amount};
        if (!read_source_information(*state.actions->source_info, packet.source, packet.incarnation,
                state.slots, F_CONTROLLER, packet.controller) ||
            !read_source_information(*state.actions->source_info, packet.source, packet.incarnation,
                state.slots, F_CREATURE, packet.creature) ||
            !read_source_information(*state.actions->source_info, packet.source, packet.incarnation,
                state.slots, OBJECT_WORDS + STAT_KEYWORDS, packet.keywords) ||
            !apply_noncombat_packets(state, &packet, 1, false, &result)) {
            return false;
        }
    }
    frame[FR_DAMAGE_RESULT_ACTUAL] = result.actual;
    frame[FR_DAMAGE_RESULT_EXCESS] = result.excess;
    frame[FR_DAMAGE_RESULT_READY] = 1;
    return true;
}
