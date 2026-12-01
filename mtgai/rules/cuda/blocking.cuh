// Each blocker blocks one attacker; an attacker may have several blockers.
// Relationships carry both object
// lifetimes; CB_BLOCKED is historical even if the blocker later leaves combat.
// Return 0 for absent, 1 for attacker, 2 for blocker and -1 for unknown facts.
__device__ int combat_participant(
    const int *header, const int *objects, const int *combat, int slot, int slots) {
    const int *row = combat + slot * COMBAT_WORDS;
    const int *obj = objects + slot * OBJECT_WORDS;
    if ((!row[CB_ATTACKING] && !row[CB_BLOCKING]) ||
        !live_source(objects, slot, row[CB_INCARNATION], slots)) {
        return 0;
    }
    if (!row[CB_KNOWN] || obj[F_CREATURE] < 0 || obj[F_CONTROLLER] < 0) {
        return -1;
    }
    if (!obj[F_CREATURE]) {
        return 0;
    }
    if (row[CB_ATTACKING]) {
        return obj[F_CONTROLLER] == header[H_ACTIVE] ? 1 : 0;
    }
    int attacker = row[CB_BLOCKING];
    if (attacker <= 0 || attacker >= slots || !combat_live(objects, combat, attacker, slots) ||
        objects[attacker * OBJECT_WORDS + F_INCARNATION] != row[CB_BLOCKING_INCARNATION] ||
        objects[attacker * OBJECT_WORDS + F_CREATURE] != 1 ||
        objects[attacker * OBJECT_WORDS + F_CONTROLLER] != header[H_ACTIVE]) {
        return 0;
    }
    return obj[F_CONTROLLER] == 1 - header[H_ACTIVE] ? 2 : 0;
}

// Summoning sickness and defender do not prevent blocking. Tapping a creature
// after declaration also does not remove it from combat; tapped is checked here.
__device__ int blocker_eligibility(const int *header, const int *objects, const int *stats,
    const int *combat, int blocker, int incarnation, int attacker, int attacker_incarnation,
    int slots) {
    if (!live_source(objects, blocker, incarnation, slots) || attacker <= 0 || attacker >= slots ||
        !live_source(objects, attacker, attacker_incarnation, slots) ||
        !combat_live(objects, combat, attacker, slots)) {
        return 0;
    }
    const int *obj = objects + blocker * OBJECT_WORDS;
    const int *row = combat + blocker * COMBAT_WORDS;
    const int *state = stats + blocker * STAT_WORDS;
    const int *attacking = combat + attacker * COMBAT_WORDS;
    const int *attacker_state = stats + attacker * STAT_WORDS;
    if (!row[CB_KNOWN] || row[CB_INCARNATION] != incarnation || obj[F_CREATURE] < 0 ||
        obj[F_TAPPED] < 0 || obj[F_CONTROLLER] < 0 || !current_keywords_known(state) ||
        state[STAT_INCARNATION] != incarnation || !current_keywords_known(attacker_state) ||
        attacker_state[STAT_INCARNATION] != attacker_incarnation) {
        return -1;
    }
    if (obj[F_CREATURE] != 1 || obj[F_CONTROLLER] != 1 - header[H_ACTIVE] || obj[F_TAPPED] ||
        objects[attacker * OBJECT_WORDS + F_CONTROLLER] != header[H_ACTIVE] ||
        (attacking[CB_DEFENDER_KIND] == DEFENDER_PLAYER &&
            attacking[CB_DEFENDER] != 1 - header[H_ACTIVE])) {
        return 0;
    }
    if (attacker_state[STAT_CANT_BE_BLOCKED]) {
        return 0;
    }
    if ((attacker_state[STAT_KEYWORDS] & KW_FLYING) &&
        !(state[STAT_KEYWORDS] & (KW_FLYING | KW_REACH))) {
        return 0;
    }
    return 1;
}

__device__ void declare_blockers(int *header, int *objects, int *stats, int *combat,
    const int *declarations, const int *command, int *events, int slots, int *logs, bool tracing,
    const CombatDefinitions &definitions) {
    if (!header[H_COMBAT_KNOWN]) {
        fail(header, ERR_UNKNOWN);
        return;
    }
    refresh_combat_membership(header, objects, combat, slots, definitions);
    if (header[H_MODE] == M_ERROR) {
        return;
    }
    int start = command[DECL_CMD_START], count = command[DECL_CMD_COUNT];
    if (command[DECL_CMD_PLAYER] != 1 - header[H_ACTIVE] || start < 0 || start > DECLARATIONS ||
        count < 0 || count > DECLARATIONS - start) {
        fail(header, ERR_COMMAND);
        return;
    }
    if (header[H_BOUNDARY_GROUP] == 2147483647) {
        fail(header, ERR_CAPACITY);
        return;
    }
    int event_count = count;
    // The complete semantic declaration is validated before any combat mutation.
    for (int index = 0; index < count; ++index) {
        const int *choice = declarations + (start + index) * DECLARATION_WORDS;
        int result = blocker_eligibility(header, objects, stats, combat, choice[BD_BLOCKER],
            choice[BD_INCARNATION], choice[BD_ATTACKER], choice[BD_ATTACKER_INCARNATION], slots);
        if (result != 1 || choice[BD_RESERVED]) {
            fail(header, result < 0 ? ERR_UNKNOWN : ERR_COMMAND);
            return;
        }
        bool first_blocker = true;
        for (int previous = 0; previous < index; ++previous) {
            const int *earlier = declarations + (start + previous) * DECLARATION_WORDS;
            if (earlier[BD_BLOCKER] == choice[BD_BLOCKER]) {
                fail(header, ERR_COMMAND);
                return;
            }
            if (earlier[BD_ATTACKER] == choice[BD_ATTACKER]) {
                first_blocker = false;
            }
        }
        event_count += first_blocker;
    }
    // CR 702.111b constrains the complete declaration, not each blocker pair.
    // Eligibility, duplicate checks and all menace counts precede mutation.
    for (int index = 0; index < count; ++index) {
        int attacker = declarations[(start + index) * DECLARATION_WORDS + BD_ATTACKER];
        if (!(stats[attacker * STAT_WORDS + STAT_KEYWORDS] & KW_MENACE)) {
            continue;
        }
        int blockers = 0;
        for (int other = 0; other < count; ++other) {
            blockers += declarations[(start + other) * DECLARATION_WORDS + BD_ATTACKER] == attacker;
        }
        if (blockers < 2) {
            fail(header, ERR_COMMAND);
            return;
        }
    }
    if (event_count > EVENTS) {
        fail(header, ERR_CAPACITY);
        return;
    }
    ++header[H_BOUNDARY_GROUP];
    header[H_EVENT_COUNT] = 0;
    header[H_EVENT] = 0;
    header[H_SCAN] = 0;
    for (int index = 0; index < count; ++index) {
        const int *choice = declarations + (start + index) * DECLARATION_WORDS;
        int blocker = choice[BD_BLOCKER], attacker = choice[BD_ATTACKER];
        int *row = combat + blocker * COMBAT_WORDS;
        row[CB_BLOCKING] = attacker;
        row[CB_BLOCKING_INCARNATION] = choice[BD_ATTACKER_INCARNATION];
        bool first_blocker = !combat[attacker * COMBAT_WORDS + CB_BLOCKED];
        combat[attacker * COMBAT_WORDS + CB_BLOCKED] = 1;
        // CR 509.3c: becoming blocked happens once, not once per blocker.
        for (int pair = 0; pair < (first_blocker ? 2 : 1); ++pair) {
            int subject = pair ? attacker : blocker, recipient = pair ? blocker : attacker;
            int *event = events + header[H_EVENT_COUNT]++ * EVENT_WORDS;
            for (int word = 0; word < EVENT_WORDS; ++word) {
                event[word] = 0;
            }
            event[E_KIND] = pair ? EV_BECAME_BLOCKED : EV_BLOCK_DECLARED;
            event[E_SUBJECT] = subject;
            event[E_INCARNATION] = objects[subject * OBJECT_WORDS + F_INCARNATION];
            event[E_CONTROLLER] = objects[subject * OBJECT_WORDS + F_CONTROLLER];
            event[E_PLAYER] = objects[subject * OBJECT_WORDS + F_CONTROLLER];
            event[E_CREATURE] = 1;
            event[E_RECIPIENT] = recipient;
            event[E_RECIPIENT_INCARNATION] = objects[recipient * OBJECT_WORDS + F_INCARNATION];
            event[E_TURN_STEP] = header[H_TURN_STEP];
            event[E_TURN] = header[H_TURN];
            event[E_GROUP] = header[H_BOUNDARY_GROUP];
        }
    }
    header[H_PASSES] = 0;
    header[H_PRIORITY] = header[H_ACTIVE];
    header[H_CONTINUATION] = CONT_PLACE_TRIGGERS;
    header[H_MODE] = count ? M_MATCH : M_STABILIZE;
    trace(header, logs, T_BLOCK_DECLARATION, 0, 0, 0, count, 1 - header[H_ACTIVE],
        header[H_BOUNDARY_GROUP], tracing);
}
