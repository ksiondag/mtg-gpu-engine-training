// Shared admitted combat services. Declarations are complete semantic choices,
// never incremental interface edits. Blocking and damage use separate shared services.
__device__ bool combat_step(int step) {
    return step == STEP_BEGIN_COMBAT || step == STEP_DECLARE_ATTACKERS ||
           step == STEP_DECLARE_BLOCKERS || step == STEP_FIRST_STRIKE_DAMAGE ||
           step == STEP_COMBAT_DAMAGE || step == STEP_END_COMBAT;
}

// This is a static permission filter, not complete casting/activation legality.
// The action announcer, not its decision provider, classifies genuine mana
// abilities. Casting and activation perform their additional legality checks.
__device__ bool action_permitted(const int *effects, int *header, const int *objects,
    const int *stats, const int *stack, const int *subscriptions, int player, int action,
    int slots) {
    if (player < 0 || player >= PLAYER_COUNT || action < 0 || action >= ACTION_COUNT) {
        return false;
    }
    if (action == ACTION_ACTIVATE_MANA) {
        return true;
    }
    for (int index = 0; index < header[H_SUBSCRIPTION_COUNT]; ++index) {
        const int *rule = subscriptions + index * SUB_WORDS;
        int kind = rule[SUB_STATIC_RULE];
        if ((kind != STATIC_COMBAT_ACTION_LOCK &&
                kind != STATIC_CONTROLLER_INSTANT_SORCERY_SPLIT_SECOND) ||
            (kind == STATIC_COMBAT_ACTION_LOCK && !combat_step(header[H_TURN_STEP])) ||
            (kind == STATIC_CONTROLLER_INSTANT_SORCERY_SPLIT_SECOND && !header[H_STACK_COUNT])) {
            continue;
        }
        if (!rule[SUB_ENABLED] ||
            !live_source(objects, rule[SUB_SOURCE], rule[SUB_INCARNATION], slots) ||
            objects[rule[SUB_SOURCE] * OBJECT_WORDS + F_DEFINITION] != rule[SUB_DEFINITION] ||
            ability_loss_timestamp(effects, objects, subscriptions, header[H_SUBSCRIPTION_COUNT],
                rule[SUB_SOURCE], slots)) {
            continue;
        }
        if (rule[SUB_STATIC_RULE] == STATIC_COMBAT_ACTION_LOCK &&
            combat_step(header[H_TURN_STEP])) {
            return false;
        }
        if (rule[SUB_STATIC_RULE] != STATIC_CONTROLLER_INSTANT_SORCERY_SPLIT_SECOND) {
            continue;
        }
        int controller = objects[rule[SUB_SOURCE] * OBJECT_WORDS + F_CONTROLLER];
        if (controller < 0 || controller >= PLAYER_COUNT) {
            fail(header, ERR_UNKNOWN);
            return false;
        }
        // CR 702.61: any applicable spell on the stack restricts both players,
        // including when a triggered ability is above it. No grant is cached.
        for (int item = 0; item < header[H_STACK_COUNT]; ++item) {
            const int *frame = stack + item * FRAME_WORDS;
            if (!frame[FR_VALID] || !frame[FR_SPELL]) {
                continue;
            }
            int slot = frame[FR_SOURCE];
            if (slot <= 0 || slot >= slots) {
                fail(header, ERR_UNKNOWN);
                return false;
            }
            const int *spell = objects + slot * OBJECT_WORDS;
            if (spell[F_ZONE] < 0) {
                fail(header, ERR_UNKNOWN);
                return false;
            }
            // Resolution may move a permanent before its frame reaches END.
            // That retained continuation is no longer a spell on the stack.
            if (!source_in_zone(objects, slot, frame[FR_INCARNATION], slots, Z_STACK)) {
                continue;
            }
            if (spell[F_CONTROLLER] < 0 || spell[F_CONTROLLER] >= PLAYER_COUNT) {
                fail(header, ERR_UNKNOWN);
                return false;
            }
            if (spell[F_CONTROLLER] != controller) {
                continue;
            }
            const int *stat = stats + slot * STAT_WORDS;
            if (stat[STAT_INCARNATION] != spell[F_INCARNATION] || stat[STAT_TYPES] < 0) {
                fail(header, ERR_UNKNOWN);
                return false;
            }
            if (stat[STAT_TYPES] & (TYPE_INSTANT | TYPE_SORCERY)) {
                return false;
            }
        }
    }
    return true;
}

__device__ void refresh_permissions(const int *effects, int *header, const int *objects,
    const int *stats, const int *stack, const int *subscriptions, int *permissions, int slots) {
    for (int player = 0; player < PLAYER_COUNT; ++player) {
        for (int action = 0; action < ACTION_COUNT; ++action) {
            permissions[player * ACTION_COUNT + action] = action_permitted(
                effects, header, objects, stats, stack, subscriptions, player, action, slots);
        }
    }
}

__device__ bool combat_live(const int *objects, const int *combat, int slot, int slots) {
    const int *row = combat + slot * COMBAT_WORDS;
    return row[CB_ATTACKING] && live_source(objects, slot, row[CB_INCARNATION], slots);
}

__device__ int combat_participant(
    const int *header, const int *objects, const int *combat, int slot, int slots);

// CR 510.4 snapshots first/double-strike membership, including zero-power
// creatures. It does not remember merely which creatures dealt positive damage.
__device__ int select_damage_step(int *header, int *objects, int *stats, int *effects, int *combat,
    int slots, const int *subscriptions, const PublicCardTypesView &definitions) {
    if (!recalculate_stats(
            header, objects, stats, effects, slots, subscriptions, false, definitions)) {
        return -1;
    }
    bool first = false;
    for (int slot = 1; slot < slots; ++slot) {
        int *row = combat + slot * COMBAT_WORDS;
        row[CB_FIRST_STEP_MEMBER] = 0;
        int role = combat_participant(header, objects, combat, slot, slots);
        if (role < 0) {
            fail(header, ERR_UNKNOWN);
            return -1;
        }
        if (!role) {
            continue;
        }
        if (!current_keywords_known(stats + slot * STAT_WORDS)) {
            fail(header, ERR_UNKNOWN);
            return -1;
        }
        int keywords = stats[slot * STAT_WORDS + STAT_KEYWORDS];
        row[CB_FIRST_STEP_MEMBER] = (keywords & (KW_FIRST_STRIKE | KW_DOUBLE_STRIKE)) != 0;
        first |= row[CB_FIRST_STEP_MEMBER] != 0;
    }
    header[H_FIRST_DAMAGE_STARTED] = first;
    return first ? STEP_FIRST_STRIKE_DAMAGE : STEP_COMBAT_DAMAGE;
}

// Current admitted planeswalker types come from public rule descriptors, never
// the presence of loyalty counters. More general type/copy producers can extend
// this characteristic service without changing decision-provider commands.
__device__ int planeswalker_defender(const int *header, const int *objects, int slot,
    int incarnation, int slots, const CombatDefinitions &definitions) {
    if (!live_source(objects, slot, incarnation, slots)) {
        return 0;
    }
    const int *obj = objects + slot * OBJECT_WORDS;
    if (obj[F_CONTROLLER] < 0) {
        return -1;
    }
    if (obj[F_CONTROLLER] == header[H_ACTIVE]) {
        return 0;
    }
    const int *card = find_card_definition(definitions.rows, definitions.count, obj[F_DEFINITION]);
    return card ? int(card[CARD_KIND] == CARD_KIND_PLANESWALKER) : -1;
}

__device__ void refresh_combat_membership(
    int *header, const int *objects, int *combat, int slots, const CombatDefinitions &definitions) {
    for (int slot = 1; slot < slots; ++slot) {
        int *row = combat + slot * COMBAT_WORDS;
        if (!row[CB_ATTACKING] && !row[CB_BLOCKING]) {
            continue;
        }
        const int *obj = objects + slot * OBJECT_WORDS;
        bool attacker = row[CB_ATTACKING];
        if (live_source(objects, slot, row[CB_INCARNATION], slots) &&
            (obj[F_CONTROLLER] < 0 || obj[F_CREATURE] < 0)) {
            fail(header, ERR_UNKNOWN);
            return;
        }
        if (!live_source(objects, slot, row[CB_INCARNATION], slots) || obj[F_CREATURE] == 0 ||
            obj[F_CONTROLLER] != (attacker ? header[H_ACTIVE] : 1 - header[H_ACTIVE])) {
            row[CB_ATTACKING] = row[CB_BLOCKING] = row[CB_BLOCKED] = 0;
            row[CB_DEFENDER_KIND] = row[CB_DEFENDER] = row[CB_DEFENDER_INCARNATION] = 0;
            continue;
        }
        if (attacker && row[CB_DEFENDER_KIND] == DEFENDER_PLANESWALKER) {
            int result = planeswalker_defender(header, objects, row[CB_DEFENDER],
                row[CB_DEFENDER_INCARNATION], slots, definitions);
            if (result < 0) {
                fail(header, ERR_UNKNOWN);
                return;
            }
            if (!result) {
                // CR 506.4c: it remains attacking and blockable, with no defender.
                row[CB_DEFENDER_KIND] = row[CB_DEFENDER] = row[CB_DEFENDER_INCARNATION] = 0;
            }
        }
    }
}

__device__ int valid_defender(const int *header, const int *objects, const int *declaration,
    int slots, const CombatDefinitions &definitions) {
    int kind = declaration[D_DEFENDER_KIND], defender = declaration[D_DEFENDER];
    if (kind == DEFENDER_PLAYER) {
        return defender >= 0 && defender < PLAYER_COUNT && defender != header[H_ACTIVE] &&
               declaration[D_DEFENDER_INCARNATION] == 0;
    }
    if (kind == DEFENDER_PLANESWALKER) {
        return planeswalker_defender(
            header, objects, defender, declaration[D_DEFENDER_INCARNATION], slots, definitions);
    }
    return 0; // Battle protectors need an additional shared rule service.
}

// Current source lifetime/controller and refreshed ability enablement own this
// static permission. It never grants keywords or changes a creature's power.
__device__ int controlled_creature_combat_rule(const int *effects, const int *header,
    const int *objects, const int *subscriptions, int slot, int rule_kind, int slots) {
    int controller = objects[slot * OBJECT_WORDS + F_CONTROLLER];
    bool unknown = false;
    for (int index = 0; index < header[H_SUBSCRIPTION_COUNT]; ++index) {
        const int *rule = subscriptions + index * SUB_WORDS;
        if (rule[SUB_STATIC_RULE] != rule_kind || !rule[SUB_ACTIVE] || !rule[SUB_ENABLED] ||
            !live_source(objects, rule[SUB_SOURCE], rule[SUB_INCARNATION], slots)) {
            continue;
        }
        const int *source = objects + rule[SUB_SOURCE] * OBJECT_WORDS;
        if (source[F_DEFINITION] != rule[SUB_DEFINITION] ||
            ability_loss_timestamp(effects, objects, subscriptions, header[H_SUBSCRIPTION_COUNT],
                rule[SUB_SOURCE], slots)) {
            continue;
        }
        if (controller < 0 || controller >= PLAYER_COUNT || source[F_CONTROLLER] < 0 ||
            source[F_CONTROLLER] >= PLAYER_COUNT) {
            unknown = true;
        } else if (source[F_CONTROLLER] == controller) {
            return 1;
        }
    }
    return unknown ? -1 : 0;
}

// This permission changes only the Defender attack restriction, never keywords.
// Query history only for a live matching ability on this exact attacker.
__device__ int defender_attack_permission(const int *effects, const int *header, const int *objects,
    const int *subscriptions, const int *look_history, const int *look_known, int slot,
    int incarnation, int slots) {
    int permission = controlled_creature_combat_rule(effects, header, objects, subscriptions, slot,
        STATIC_CONTROLLER_ATTACK_WITH_DEFENDER, slots);
    if (permission == 1) {
        return 1;
    }
    bool unknown = permission < 0;
    for (int index = 0; index < header[H_SUBSCRIPTION_COUNT]; ++index) {
        const int *rule = subscriptions + index * SUB_WORDS;
        if (rule[SUB_ACTIVE] && rule[SUB_ENABLED] &&
            rule[SUB_STATIC_RULE] == STATIC_SELF_ATTACK_WITH_DEFENDER_AFTER_LOOK &&
            rule[SUB_SOURCE] == slot && rule[SUB_INCARNATION] == incarnation &&
            rule[SUB_DEFINITION] == objects[slot * OBJECT_WORDS + F_DEFINITION] &&
            live_source(objects, slot, incarnation, slots)) {
            int looked = player_looked_this_turn(
                look_history, look_known, objects[slot * OBJECT_WORDS + F_CONTROLLER]);
            if (looked == 1) {
                return 1;
            }
            unknown |= looked < 0;
        }
    }
    return unknown ? -1 : 0;
}

// Shared submission predicate; a future legal-option mask can call it too.
// Return unknown separately from illegal instead of guessing hidden facts.
__device__ int attacker_eligibility(const int *effects, const int *header, const int *objects,
    const int *stats, const int *combat, int slot, int incarnation, int slots,
    const int *subscriptions, const int *look_history, const int *look_known) {
    if (!live_source(objects, slot, incarnation, slots)) {
        return 0;
    }
    const int *object = objects + slot * OBJECT_WORDS;
    const int *row = combat + slot * COMBAT_WORDS;
    const int *state = stats + slot * STAT_WORDS;
    if (!row[CB_KNOWN] || row[CB_INCARNATION] != incarnation || !current_keywords_known(state) ||
        state[STAT_INCARNATION] != incarnation || object[F_CREATURE] < 0 || object[F_TAPPED] < 0 ||
        object[F_CONTROLLER] < 0 || row[CB_CONTROLLED_SINCE_START] > 1 ||
        state[STAT_KEYWORDS] < 0 || (state[STAT_KEYWORDS] & ~KEYWORD_MASK)) {
        return -1;
    }
    int keywords = state[STAT_KEYWORDS];
    if (object[F_CREATURE] != 1 || object[F_CONTROLLER] != header[H_ACTIVE] || object[F_TAPPED]) {
        return 0;
    }
    int ready = creature_ready(row, state, incarnation, keywords);
    if (ready == 0) {
        return 0;
    }
    if (keywords & KW_DEFENDER) {
        int permission = defender_attack_permission(effects, header, objects, subscriptions,
            look_history, look_known, slot, incarnation, slots);
        // A known restriction decides illegality even if another requirement
        // is unknown. Unknown is returned only when no known false remains.
        if (permission == 0) {
            return 0;
        }
        if (permission < 0) {
            return -1;
        }
    }
    return ready;
}

// CR 508.1c: restrictions apply to the complete attack declaration. This
// granted ability limits each controlled planeswalker separately; it does not
// limit attacks against the player or consume a per-combat counter.
__device__ int planeswalker_attack_limits_error(const int *effects, const int *header,
    const int *objects, const int *subscriptions, const int *declarations, int start, int count,
    int slots) {
    for (int index = 0; index < count; ++index) {
        const int *declaration = declarations + (start + index) * DECLARATION_WORDS;
        if (declaration[D_DEFENDER_KIND] != DEFENDER_PLANESWALKER) {
            continue;
        }
        int defender = declaration[D_DEFENDER];
        int controller = objects[defender * OBJECT_WORDS + F_CONTROLLER];
        int attackers = 0;
        for (int other = 0; other < count; ++other) {
            const int *candidate = declarations + (start + other) * DECLARATION_WORDS;
            attackers += candidate[D_DEFENDER_KIND] == DEFENDER_PLANESWALKER &&
                         candidate[D_DEFENDER] == defender;
        }
        for (int rule_index = 0; rule_index < header[H_SUBSCRIPTION_COUNT]; ++rule_index) {
            const int *rule = subscriptions + rule_index * SUB_WORDS;
            if (!rule[SUB_ENABLED] ||
                rule[SUB_STATIC_RULE] != STATIC_CONTROLLED_PLANESWALKER_ATTACK_LIMIT ||
                !live_source(objects, rule[SUB_SOURCE], rule[SUB_INCARNATION], slots)) {
                continue;
            }
            const int *source = objects + rule[SUB_SOURCE] * OBJECT_WORDS;
            if (source[F_DEFINITION] != rule[SUB_DEFINITION] ||
                ability_loss_timestamp(effects, objects, subscriptions,
                    header[H_SUBSCRIPTION_COUNT], rule[SUB_SOURCE], slots)) {
                continue;
            }
            int maximum = rule[SUB_STATIC_VALUE];
            if (maximum < 1) {
                return ERR_PROGRAM;
            }
            if (attackers <= maximum) {
                continue;
            }
            if (source[F_CONTROLLER] < 0 || source[F_CONTROLLER] >= PLAYER_COUNT) {
                return ERR_UNKNOWN;
            }
            if (source[F_CONTROLLER] == controller) {
                return ERR_COMMAND;
            }
        }
    }
    return 0;
}

__device__ bool validate_planeswalker_attack_limits(const int *effects, int *header,
    const int *objects, const int *subscriptions, const int *declarations, int start, int count,
    int slots) {
    int error = planeswalker_attack_limits_error(
        effects, header, objects, subscriptions, declarations, start, count, slots);
    if (error) {
        fail(header, error);
    }
    return !error;
}

__device__ void declare_attackers(const int *effects, int *header, int *objects, int *stats,
    int *combat, const int *declarations, const int *command, int *events, int slots, int *logs,
    bool tracing, const CombatDefinitions &definitions, const int *subscriptions,
    const int *look_history, const int *look_known, int *turn_objects) {
    if (!header[H_COMBAT_KNOWN]) {
        fail(header, ERR_UNKNOWN);
        return;
    }
    int start = command[DECL_CMD_START], count = command[DECL_CMD_COUNT];
    if (command[DECL_CMD_PLAYER] != header[H_ACTIVE] || start < 0 || start > DECLARATIONS ||
        count < 0 || count > DECLARATIONS - start || count > EVENTS) {
        fail(header, ERR_COMMAND);
        return;
    }
    // Validate the entire declaration before tapping or changing combat state.
    for (int index = 0; index < count; ++index) {
        const int *decl = declarations + (start + index) * DECLARATION_WORDS;
        int slot = decl[D_SLOT];
        int defender = valid_defender(header, objects, decl, slots, definitions);
        if (!live_source(objects, slot, decl[D_INCARNATION], slots) || defender != 1) {
            fail(header, defender < 0 ? ERR_UNKNOWN : ERR_COMMAND);
            return;
        }
        int eligible = attacker_eligibility(effects, header, objects, stats, combat, slot,
            decl[D_INCARNATION], slots, subscriptions, look_history, look_known);
        if (eligible != 1) {
            fail(header, eligible < 0 ? ERR_UNKNOWN : ERR_COMMAND);
            return;
        }
        for (int previous = 0; previous < index; ++previous) {
            if (declarations[(start + previous) * DECLARATION_WORDS + D_SLOT] == slot) {
                fail(header, ERR_COMMAND);
                return;
            }
        }
    }
    if (!validate_planeswalker_attack_limits(
            effects, header, objects, subscriptions, declarations, start, count, slots)) {
        return;
    }
    if (header[H_BOUNDARY_GROUP] == 2147483647) {
        fail(header, ERR_CAPACITY);
        return;
    }
    ++header[H_BOUNDARY_GROUP];
    // Whether combat was declared is historical. Departures before blockers do
    // not retroactively skip the remaining combat steps (CR 508.8).
    header[H_COMBAT_HAD_ATTACKERS] = count != 0;
    for (int slot = 1; slot < slots; ++slot) {
        int *row = combat + slot * COMBAT_WORDS;
        for (int field = CB_ATTACKING; field < COMBAT_WORDS; ++field) {
            row[field] = 0;
        }
    }
    header[H_EVENT_COUNT] = count;
    header[H_EVENT] = 0;
    header[H_SCAN] = 0;
    for (int index = 0; index < count; ++index) {
        const int *decl = declarations + (start + index) * DECLARATION_WORDS;
        int slot = decl[D_SLOT];
        int *row = combat + slot * COMBAT_WORDS;
        row[CB_ATTACKING] = 1;
        int *history = turn_objects + slot * TURN_OBJECT_WORDS;
        history[TO_ATTACK_INCARNATION] = objects[slot * OBJECT_WORDS + F_INCARNATION];
        history[TO_LAST_ATTACK_TURN] = header[H_TURN];
        history[TO_ATTACK_HISTORY_TURN] = header[H_TURN];
        row[CB_DEFENDER_KIND] = decl[D_DEFENDER_KIND];
        row[CB_DEFENDER] = decl[D_DEFENDER];
        row[CB_DEFENDER_INCARNATION] = decl[D_DEFENDER_INCARNATION];
        if (!(stats[slot * STAT_WORDS + STAT_KEYWORDS] & KW_VIGILANCE)) {
            objects[slot * OBJECT_WORDS + F_TAPPED] = 1;
        }
        // CR 506.6: count only declarations attacking this particular player.
        // Attacks at planeswalkers or battles do not affect player-alone triggers.
        int against = 0;
        if (decl[D_DEFENDER_KIND] == DEFENDER_PLAYER) {
            for (int other = 0; other < count; ++other) {
                const int *candidate = declarations + (start + other) * DECLARATION_WORDS;
                against += candidate[D_DEFENDER_KIND] == DEFENDER_PLAYER &&
                           candidate[D_DEFENDER] == decl[D_DEFENDER];
            }
        }
        int *event = events + index * EVENT_WORDS;
        for (int word = 0; word < EVENT_WORDS; ++word) {
            event[word] = 0;
        }
        event[E_KIND] = EV_ATTACK_DECLARED;
        event[E_SUBJECT] = slot;
        event[E_INCARNATION] = decl[D_INCARNATION];
        event[E_CONTROLLER] = header[H_ACTIVE];
        event[E_PLAYER] = header[H_ACTIVE];
        event[E_CREATURE] = 1;
        event[E_TURN_STEP] = header[H_TURN_STEP];
        event[E_TURN] = header[H_TURN];
        event[E_DEFENDER_KIND] = decl[D_DEFENDER_KIND];
        event[E_DEFENDER] = decl[D_DEFENDER];
        event[E_DEFENDER_INCARNATION] = decl[D_DEFENDER_INCARNATION];
        event[E_ATTACKERS_AT_PLAYER] = against;
        // A declaration has one PLAYER_ATTACKS occurrence (CR 508.3d).
        event[E_AMOUNT] = index + 1;
        event[E_GROUP] = header[H_BOUNDARY_GROUP];
    }
    header[H_PASSES] = 0;
    header[H_PRIORITY] = header[H_ACTIVE];
    header[H_MODE] = count ? M_MATCH : M_STABILIZE;
    header[H_CONTINUATION] = CONT_PLACE_TRIGGERS;
    trace(header, logs, T_DECLARATION, 0, 0, 0, count, header[H_ACTIVE], header[H_BOUNDARY_GROUP],
        tracing);
}
