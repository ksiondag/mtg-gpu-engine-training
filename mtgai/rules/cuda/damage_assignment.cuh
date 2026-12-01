// Positive IDs identify creature slots; negative -(player+1) IDs identify players.
__device__ int packet_recipient(const int *event) {
    return event[E_RECIPIENT] ? event[E_RECIPIENT] : -event[E_PLAYER] - 1;
}

// CR 702.2c/702.19b: count marked damage and every simultaneous assignment.
// Positive assignment from any deathtouch source is lethal for this purpose,
// independently of indestructibility and damage actually dealt.
__device__ bool assignment_is_lethal(const int *objects, const int *stats, const int *events,
    int packets, const int *declarations, int start, int count, int recipient) {
    long long total = objects[recipient * OBJECT_WORDS + F_DAMAGE];
    bool deathtouch = false;
    for (int packet = 0; packet < packets; ++packet) {
        const int *event = events + packet * EVENT_WORDS;
        if (event[E_KIND] == EV_COMBAT_DAMAGE_CREATURE && packet_recipient(event) == recipient &&
            event[E_AMOUNT] > 0) {
            total += event[E_AMOUNT];
            deathtouch |=
                (stats[event[E_SUBJECT] * STAT_WORDS + STAT_KEYWORDS] & KW_DEATHTOUCH) != 0;
        }
    }
    for (int index = 0; index < count; ++index) {
        const int *choice = declarations + (start + index) * DECLARATION_WORDS;
        if (choice[DA_RECIPIENT] == recipient && choice[DA_AMOUNT] > 0) {
            total += choice[DA_AMOUNT];
            deathtouch |=
                (stats[choice[DA_SOURCE] * STAT_WORDS + STAT_KEYWORDS] & KW_DEATHTOUCH) != 0;
        }
    }
    return deathtouch || total >= stats[recipient * STAT_WORDS + STAT_TOUGHNESS];
}

// CR 510.1c/e: the complete player allocation is checked before accepting it.
// Zero is legal for an individual blocker. No obsolete damage ordering is imposed.
__device__ bool validate_combat_damage_assignment(int *header, const int *objects, const int *stats,
    const int *declarations, const int *command, const int *events, int slots) {
    int start = command[DAMAGE_CMD_START], count = command[DAMAGE_CMD_COUNT];
    if (header[H_MODE] != M_DAMAGE_ASSIGNMENT || command[DAMAGE_CMD_PLAYER] != header[H_ACTIVE] ||
        command[DAMAGE_CMD_REQUEST] != header[H_DAMAGE_REQUEST_ID] || start < 0 ||
        start > DECLARATIONS || count <= 0 || count > DECLARATIONS - start) {
        fail(header, ERR_COMMAND);
        return false;
    }
    int required = 0;
    for (int index = 0; index < header[H_DAMAGE_PACKET_COUNT]; ++index) {
        int amount = events[index * EVENT_WORDS + E_AMOUNT];
        if (amount < 0) {
            const int *event = events + index * EVENT_WORDS;
            int total;
            if (!decode_pending_assignment_total(header, objects, stats, event, slots, total)) {
                return false;
            }
            for (int previous = 0; previous < index; ++previous) {
                const int *earlier = events + previous * EVENT_WORDS;
                if (earlier[E_AMOUNT] < 0 && earlier[E_SUBJECT] == event[E_SUBJECT] &&
                    earlier[E_INCARNATION] == event[E_INCARNATION]) {
                    int earlier_total;
                    if (!decode_pending_assignment_total(
                            header, objects, stats, earlier, slots, earlier_total)) {
                        return false;
                    }
                    if (earlier_total != total) {
                        fail(header, ERR_COMMAND);
                        return false;
                    }
                }
            }
            ++required;
        }
    }
    if (count != required) {
        fail(header, ERR_COMMAND);
        return false;
    }
    for (int index = 0; index < count; ++index) {
        const int *choice = declarations + (start + index) * DECLARATION_WORDS;
        int source = choice[DA_SOURCE], recipient = choice[DA_RECIPIENT];
        bool recipient_valid =
            recipient > 0 ? live_source(objects, recipient, choice[DA_RECIPIENT_INCARNATION], slots)
                          : recipient >= -PLAYER_COUNT && recipient < 0 &&
                                choice[DA_RECIPIENT_INCARNATION] == 0;
        if (!live_source(objects, source, choice[DA_INCARNATION], slots) || !recipient_valid ||
            choice[DA_AMOUNT] < 0) {
            fail(header, ERR_COMMAND);
            return false;
        }
        bool found = false;
        int expected = 0;
        for (int packet = 0; packet < header[H_DAMAGE_PACKET_COUNT]; ++packet) {
            const int *event = events + packet * EVENT_WORDS;
            if (event[E_AMOUNT] < 0 && event[E_SUBJECT] == source &&
                event[E_INCARNATION] == choice[DA_INCARNATION]) {
                if (!decode_pending_assignment_total(
                        header, objects, stats, event, slots, expected)) {
                    return false;
                }
            }
            found |= event[E_AMOUNT] < 0 && event[E_SUBJECT] == source &&
                     event[E_INCARNATION] == choice[DA_INCARNATION] &&
                     packet_recipient(event) == recipient &&
                     event[E_RECIPIENT_INCARNATION] == choice[DA_RECIPIENT_INCARNATION];
        }
        long long total = 0;
        for (int other = 0; other < count; ++other) {
            const int *candidate = declarations + (start + other) * DECLARATION_WORDS;
            if (candidate[DA_SOURCE] == source) {
                total += candidate[DA_AMOUNT];
                if (other < index && candidate[DA_RECIPIENT] == recipient) {
                    fail(header, ERR_COMMAND);
                    return false;
                }
            }
        }
        if (!found || total != expected) {
            fail(header, ERR_COMMAND);
            return false;
        }
    }
    // CR 702.19b: positive player damage requires lethal assignment to every
    // blocker, including marked damage and other simultaneous assignments.
    // A zero player amount permits any otherwise legal division among blockers.
    for (int index = 0; index < count; ++index) {
        const int *choice = declarations + (start + index) * DECLARATION_WORDS;
        bool defender_edge = false;
        for (int packet = 0; packet < header[H_DAMAGE_PACKET_COUNT]; ++packet) {
            const int *event = events + packet * EVENT_WORDS;
            defender_edge |= event[E_SUBJECT] == choice[DA_SOURCE] &&
                             packet_recipient(event) == choice[DA_RECIPIENT] &&
                             event[E_KIND] != EV_COMBAT_DAMAGE_CREATURE;
        }
        if (!defender_edge || !choice[DA_AMOUNT]) {
            continue;
        }
        for (int packet = 0; packet < header[H_DAMAGE_PACKET_COUNT]; ++packet) {
            const int *event = events + packet * EVENT_WORDS;
            if (event[E_SUBJECT] != choice[DA_SOURCE] ||
                event[E_KIND] != EV_COMBAT_DAMAGE_CREATURE) {
                continue;
            }
            int recipient = event[E_RECIPIENT];
            int marked = objects[recipient * OBJECT_WORDS + F_DAMAGE];
            const int *state = stats + recipient * STAT_WORDS;
            if (!current_pt_known(state) || marked < 0) {
                fail(header, ERR_UNKNOWN);
                return false;
            }
            if (!assignment_is_lethal(objects, stats, events, header[H_DAMAGE_PACKET_COUNT],
                    declarations, start, count, recipient)) {
                fail(header, ERR_COMMAND);
                return false;
            }
        }
    }
    return true;
}

__device__ void assign_combat_damage(int *header, const int *objects, const int *stats,
    const int *declarations, const int *command, int *events, int slots, int *logs, bool tracing) {
    if (!validate_combat_damage_assignment(
            header, objects, stats, declarations, command, events, slots)) {
        return;
    }
    int start = command[DAMAGE_CMD_START], count = command[DAMAGE_CMD_COUNT];
    // No accepted amount is written until every edge and source total is valid.
    for (int index = 0; index < count; ++index) {
        const int *choice = declarations + (start + index) * DECLARATION_WORDS;
        for (int packet = 0; packet < header[H_DAMAGE_PACKET_COUNT]; ++packet) {
            int *event = events + packet * EVENT_WORDS;
            if (event[E_SUBJECT] == choice[DA_SOURCE] &&
                packet_recipient(event) == choice[DA_RECIPIENT]) {
                event[E_AMOUNT] = choice[DA_AMOUNT];
            }
        }
    }
    header[H_DAMAGE_READY] = 1;
    header[H_MODE] = M_TURN_ACTION;
    trace(header, logs, T_DAMAGE_ASSIGNMENT, 0, 0, 0, header[H_DAMAGE_REQUEST_ID], count,
        header[H_BOUNDARY_GROUP], tracing);
}
