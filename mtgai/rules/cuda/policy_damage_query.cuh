// Complete simultaneous allocation prefixes. The maintained complete validator
// owns lethal, deathtouch, trample and recipient legality for every witness.
// Creature edges precede defenders; this is a constructor order, not a rule.
// One launch advances at most DP_SEARCH_QUANTUM exact search transitions.
// Search state and finished amount bits live in the existing checkpointed arena;
// no incomplete amount palette is observable while any witness is undecided.
static __device__ void policy_damage_completion(int *scratch, const int *header, const int *objects,
    const int *stats, const int *events, int *declarations, const int *totals, int cursor,
    int count, const int *command, int slots, int remaining, bool last, int *record, int &error) {
    int fixed = cursor + 1;
    if (record[DP_SEARCH_STATUS] != DP_SEARCH_PENDING) {
        record[DP_SEARCH_STATUS] = DP_SEARCH_PENDING;
        record[DP_SEARCH_PREFIX_CURSOR] = cursor;
        record[DP_SEARCH_AMOUNT] = last ? remaining : 0;
        record[DP_SEARCH_DEPTH] = fixed;
        record[DP_SEARCH_ENTERING] = 1;
        for (int word = 0; word < 8; ++word) {
            record[DP_SEARCH_LEGAL_0 + word] = 0;
        }
        for (int index = fixed; index < count; ++index) {
            record[DP_SEARCH_ASSIGN_0 + index] = 0;
        }
    }
    for (int index = fixed; index < count; ++index) {
        declarations[index * DECLARATION_WORDS + DA_AMOUNT] = record[DP_SEARCH_ASSIGN_0 + index];
    }
    for (int transition = 0; transition < DP_SEARCH_QUANTUM; ++transition) {
        int amount = record[DP_SEARCH_AMOUNT];
        if (amount > remaining) {
            record[DP_SEARCH_STATUS] = DP_SEARCH_READY;
            return;
        }
        declarations[cursor * DECLARATION_WORDS + DA_AMOUNT] = amount;
        int depth = record[DP_SEARCH_DEPTH];
        if (depth < fixed || depth == count) {
            bool accepted = false;
            if (depth == count) {
                for (int word = 0; word < HEADER_WORDS; ++word) {
                    scratch[word] = header[word];
                }
                accepted = validate_combat_damage_assignment(
                    scratch, objects, stats, declarations, command, events, slots);
                if (!accepted && scratch[H_ERROR] != ERR_COMMAND) {
                    error = scratch[H_ERROR];
                    return;
                }
            }
            if (accepted || depth < fixed) {
                if (accepted) {
                    record[DP_SEARCH_LEGAL_0 + (amount >> 5)] |= int(1u << (amount & 31));
                }
                record[DP_SEARCH_AMOUNT] = last ? remaining + 1 : amount + 1;
                record[DP_SEARCH_DEPTH] = fixed;
                record[DP_SEARCH_ENTERING] = 1;
            } else {
                --record[DP_SEARCH_DEPTH];
                record[DP_SEARCH_ENTERING] = 0;
            }
            continue;
        }
        int *row = declarations + depth * DECLARATION_WORDS;
        if (record[DP_SEARCH_ENTERING]) {
            int available = totals[depth];
            for (int previous = 0; previous < depth; ++previous) {
                const int *earlier = declarations + previous * DECLARATION_WORDS;
                if (earlier[DA_SOURCE] == row[DA_SOURCE]) {
                    available -= earlier[DA_AMOUNT];
                }
            }
            record[DP_SEARCH_NEXT_0 + depth] = available;
        }
        int next = record[DP_SEARCH_NEXT_0 + depth];
        if (next < 0) {
            --record[DP_SEARCH_DEPTH];
            record[DP_SEARCH_ENTERING] = 0;
            continue;
        }
        bool source_last = true;
        for (int later = depth + 1; later < count; ++later) {
            source_last &= declarations[later * DECLARATION_WORDS + DA_SOURCE] != row[DA_SOURCE];
        }
        row[DA_AMOUNT] = next;
        record[DP_SEARCH_ASSIGN_0 + depth] = next;
        record[DP_SEARCH_NEXT_0 + depth] = source_last ? -1 : next - 1;
        ++record[DP_SEARCH_DEPTH];
        record[DP_SEARCH_ENTERING] = 1;
    }
    if (record[DP_SEARCH_AMOUNT] > remaining) {
        record[DP_SEARCH_STATUS] = DP_SEARCH_READY;
    }
}

extern "C" __global__ void rules_policy_damage_query(const int *all_headers, const int *all_objects,
    const int *all_stats, const int *all_events, const int *all_meta, int *all_records,
    PolicyDamageInfo *all_info, bool *all_legal, int games, int slots) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    const int *header = all_headers + game * HEADER_WORDS;
    if (header[H_MODE] != M_DAMAGE_ASSIGNMENT) {
        return;
    }
    PolicyDamageInfo &info = all_info[game];
    bool *legal = all_legal + game * 256;
    info = {};
    info.error = -1;
    for (int amount = 0; amount < 256; ++amount) {
        legal[amount] = false;
    }
    const int *objects = all_objects + (long long)game * slots * OBJECT_WORDS;
    const int *stats = all_stats + (long long)game * slots * STAT_WORDS;
    const int *events = all_events + game * EVENTS * EVENT_WORDS;
    const int *meta = all_meta + game * DP_META_WORDS;
    int *record = all_records + game * POLICY_RECORD_WORDS;
    int packets = header[H_DAMAGE_PACKET_COUNT];
    if (packets < 1 || packets > EVENTS) {
        return;
    }
    bool existing = meta[DP_META_MODE] == DP_MODE_DAMAGE &&
                    (meta[DP_META_STATUS] == 1 || record[DP_SEARCH_STATUS] == DP_SEARCH_PENDING) &&
                    meta[DP_META_BOUNDARY_STEPS] == header[H_STEPS];
    if (existing && !policy_damage_lease(header, objects, events, record, slots)) {
        info.error = -2;
        return;
    }
    int selected[DECLARATIONS], totals[DECLARATIONS], count = 0;
    for (int creature = 1; creature >= 0; --creature) {
        for (int packet = 0; packet < packets; ++packet) {
            const int *event = events + packet * EVENT_WORDS;
            if (event[E_AMOUNT] < 0 &&
                int(event[E_KIND] == EV_COMBAT_DAMAGE_CREATURE) == creature) {
                if (count == DECLARATIONS) {
                    return;
                }
                selected[count++] = packet;
            }
        }
    }
    if (!count) {
        return;
    }
    int scratch[HEADER_WORDS];
    for (int index = 0; index < count; ++index) {
        const int *event = events + selected[index] * EVENT_WORDS;
        for (int word = 0; word < HEADER_WORDS; ++word) {
            scratch[word] = header[word];
        }
        int decoded;
        if (!decode_pending_assignment_total(scratch, objects, stats, event, slots, decoded)) {
            info.error = scratch[H_ERROR];
            return;
        }
        if (decoded <= 0 || decoded >= 256) {
            return;
        }
        for (int previous = 0; previous < index; ++previous) {
            const int *earlier = events + selected[previous] * EVENT_WORDS;
            if (earlier[E_SUBJECT] == event[E_SUBJECT] &&
                earlier[E_INCARNATION] == event[E_INCARNATION] && totals[previous] != decoded) {
                return;
            }
        }
        totals[index] = decoded;
    }
    if (!existing) {
        const int *first = events + selected[0] * EVENT_WORDS;
        record[DP_REQUEST] = header[H_DAMAGE_REQUEST_ID];
        record[DP_ACTOR] = header[H_ACTIVE];
        record[DP_SOURCE] = first[E_SUBJECT];
        record[DP_INCARNATION] = first[E_INCARNATION];
        record[DP_TOTAL] = totals[0];
        record[DP_PACKET_COUNT] = packets;
        record[DP_COUNT] = count;
        record[DP_CURSOR] = record[DP_RESERVED] = 0;
        record[DP_SEARCH_STATUS] = DP_SEARCH_EMPTY;
        record[DP_STEPS] = header[H_STEPS];
        record[DP_TURN] = header[H_TURN];
        record[DP_STEP] = header[H_TURN_STEP];
        for (int index = 0; index < count; ++index) {
            record[DP_PACKET_0 + index] = selected[index];
            record[DP_AMOUNT_0 + index] = -1;
        }
        for (int packet = 0; packet < packets; ++packet) {
            for (int word = 0; word < DP_PACKET_WORDS; ++word) {
                record[DP_ENVELOPE_0 + packet * DP_PACKET_WORDS + word] =
                    policy_damage_packet_word(events + packet * EVENT_WORDS, word);
            }
        }
    }
    if (!policy_damage_lease(header, objects, events, record, slots) || record[DP_COUNT] != count) {
        info.error = -2;
        return;
    }
    int cursor = record[DP_CURSOR];
    if (record[DP_SEARCH_STATUS] == DP_SEARCH_PENDING &&
        (record[DP_SEARCH_PREFIX_CURSOR] != cursor || record[DP_SEARCH_DEPTH] < cursor ||
            record[DP_SEARCH_DEPTH] > count || record[DP_SEARCH_AMOUNT] < 0 ||
            record[DP_SEARCH_AMOUNT] > 256)) {
        info.error = -2;
        return;
    }
    const int *first = events + selected[cursor] * EVENT_WORDS;
    int reserved = 0;
    for (int index = 0; index < count; ++index) {
        const int *event = events + selected[index] * EVENT_WORDS;
        if (record[DP_PACKET_0 + index] != selected[index] ||
            (index < cursor &&
                (record[DP_AMOUNT_0 + index] < 0 || record[DP_AMOUNT_0 + index] > totals[index]))) {
            info.error = -2;
            return;
        }
        if (index < cursor && event[E_SUBJECT] == first[E_SUBJECT]) {
            reserved += record[DP_AMOUNT_0 + index];
        }
    }
    int remaining = totals[cursor] - reserved;
    if (remaining < 0 || remaining > totals[cursor]) {
        info.error = -2;
        return;
    }
    record[DP_SOURCE] = first[E_SUBJECT];
    record[DP_INCARNATION] = first[E_INCARNATION];
    record[DP_TOTAL] = totals[cursor];
    record[DP_RESERVED] = reserved;
    // The secondary display role belongs to this source too. It never names a
    // different attacker's blocker merely because that edge is the next packet.
    const int *second = first;
    for (int index = cursor + 1; index < count; ++index) {
        const int *event = events + selected[index] * EVENT_WORDS;
        if (event[E_SUBJECT] == first[E_SUBJECT]) {
            second = event;
            break;
        }
    }
    info.source = first[E_SUBJECT];
    info.incarnation = first[E_INCARNATION];
    info.first = first[E_RECIPIENT] ? first[E_RECIPIENT] : -first[E_PLAYER] - 1;
    info.first_incarnation = first[E_RECIPIENT_INCARNATION];
    info.second = second[E_RECIPIENT] ? second[E_RECIPIENT] : -second[E_PLAYER] - 1;
    info.second_incarnation = second[E_RECIPIENT_INCARNATION];
    info.total = remaining;
    info.request = record[DP_REQUEST];
    int declarations[DECLARATIONS * DECLARATION_WORDS];
    for (int index = 0; index < count; ++index) {
        const int *event = events + selected[index] * EVENT_WORDS;
        int *row = declarations + index * DECLARATION_WORDS;
        row[DA_SOURCE] = event[E_SUBJECT];
        row[DA_INCARNATION] = event[E_INCARNATION];
        row[DA_RECIPIENT] = event[E_RECIPIENT] ? event[E_RECIPIENT] : -event[E_PLAYER] - 1;
        row[DA_RECIPIENT_INCARNATION] = event[E_RECIPIENT_INCARNATION];
        row[DA_AMOUNT] = index < cursor ? record[DP_AMOUNT_0 + index] : 0;
    }
    int command[COMMAND_WORDS] = {CMD_ASSIGN_DAMAGE, 0, count, header[H_ACTIVE], info.request};
    info.error = 0;
    bool last = true;
    for (int index = cursor + 1; index < count; ++index) {
        last &= declarations[index * DECLARATION_WORDS + DA_SOURCE] != info.source;
    }
    if (record[DP_SEARCH_STATUS] != DP_SEARCH_READY) {
        policy_damage_completion(scratch, header, objects, stats, events, declarations, totals,
            cursor, count, command, slots, remaining, last, record, info.error);
        if (info.error) {
            return;
        }
    }
    if (record[DP_SEARCH_STATUS] == DP_SEARCH_PENDING) {
        info.error = DP_QUERY_PENDING;
        return;
    }
    for (int amount = 0; amount <= remaining; ++amount) {
        legal[amount] =
            (unsigned(record[DP_SEARCH_LEGAL_0 + (amount >> 5)]) & (1u << (amount & 31))) != 0;
    }
}
