// Boundary driver for the admitted rules slice (CR 117.4 and 500.2-500.6).
// The imported root is already after its turn-based actions. Future boundaries
// requiring an unimplemented action wait explicitly instead of skipping it.

__device__ bool supported_priority_root(int step) {
    return step == STEP_UPKEEP || step == STEP_DRAW || step == STEP_FIRST_MAIN ||
           step == STEP_BEGIN_COMBAT || step == STEP_DECLARE_ATTACKERS ||
           step == STEP_DECLARE_BLOCKERS || step == STEP_END_COMBAT || step == STEP_SECOND_MAIN ||
           step == STEP_END;
}

__device__ int select_damage_step(int *header, int *objects, int *stats, int *effects, int *combat,
    int slots, const int *subscriptions, const PublicCardTypesView &definitions);

__device__ void advance_boundary(int *header, int *objects, int *stats, int *effects, int *combat,
    int slots, int *events, int *mana, int *look_history, int *logs, bool tracing, int *look_known,
    const int *subscriptions, int *restricted_mana, const PublicCardTypesView &definitions,
    const ManaObservationView &mana_observer) {
    int next_step = -1;
    switch (header[H_TURN_STEP]) {
    case STEP_UNTAP:
        next_step = STEP_UPKEEP;
        break;
    case STEP_UPKEEP:
        // CR 103.8a: the first player skips the entire first draw step.
        next_step = header[H_TURN_CYCLE] && header[H_TURN] == 1 ? STEP_FIRST_MAIN : STEP_DRAW;
        break;
    case STEP_DRAW:
        next_step = STEP_FIRST_MAIN;
        break;
    case STEP_FIRST_MAIN:
        next_step = STEP_BEGIN_COMBAT;
        break;
    case STEP_BEGIN_COMBAT:
        next_step = STEP_DECLARE_ATTACKERS;
        break;
    case STEP_DECLARE_ATTACKERS:
        next_step = header[H_COMBAT_HAD_ATTACKERS] ? STEP_DECLARE_BLOCKERS : STEP_END_COMBAT;
        break;
    case STEP_DECLARE_BLOCKERS:
        next_step = select_damage_step(
            header, objects, stats, effects, combat, slots, subscriptions, definitions);
        if (next_step < 0) {
            return;
        }
        break;
    case STEP_FIRST_STRIKE_DAMAGE:
        next_step = STEP_COMBAT_DAMAGE;
        break;
    case STEP_COMBAT_DAMAGE:
        next_step = STEP_END_COMBAT;
        break;
    case STEP_END_COMBAT:
        next_step = STEP_SECOND_MAIN;
        break;
    case STEP_SECOND_MAIN:
        next_step = STEP_END;
        break;
    case STEP_END:
        next_step = STEP_CLEANUP;
        break;
    case STEP_CLEANUP:
        next_step = header[H_CLEANUP_STAGE] == 2 ? STEP_CLEANUP : STEP_UNTAP;
        break;
    default:
        fail(header, ERR_COMMAND);
        return;
    }
    if (next_step == STEP_DRAW) {
        int skipped = player_draw_step_skipped(
            effects, header, objects, subscriptions, slots, header[H_ACTIVE]);
        if (skipped < 0) {
            return;
        }
        if (skipped) {
            next_step = STEP_FIRST_MAIN;
        }
    }
    if (header[H_BOUNDARY_GROUP] == 2147483647) {
        fail(header, ERR_CAPACITY);
        return;
    }
    // The current pool contains ordinary mana only. Expiry belongs to leaving
    // each step/phase, not to resolving a spell/ability or merely passing once.
    for (int index = 0; index < MANA_WORDS; ++index) {
        mana[index] = 0;
    }
    clear_restricted_mana(restricted_mana);
    observe_mana(mana_observer, header, MO_KIND_EXPIRE, -1, 0, 0, 0, 0, -1, MR_NONE, 0,
        MO_REASON_BOUNDARY, 0);
    if (next_step == STEP_UNTAP) {
        if (header[H_TURN] == 2147483647) {
            fail(header, ERR_CAPACITY);
            return;
        }
        ++header[H_TURN];
        header[H_LIFE_GAINED0] = header[H_LIFE_GAINED1] = 0;
        header[H_LIFE_GAINED_KNOWN] = (1 << PLAYER_COUNT) - 1;
        header[H_ACTIVE] = 1 - header[H_ACTIVE];
        header[H_CREATURE_DEATHS] = 0;
        for (int player = 0; player < PLAYER_COUNT; ++player) {
            header[H_NONCREATURE_CASTS0 + player] = 0;
            header[H_SPELL_ACTIVITY0 + player] = 0;
            header[H_CARDS_DRAWN0 + player] = 0;
            header[H_CARDS_DISCARDED0 + player] = 0;
            header[H_LIBRARY_GRAVEYARD_CARDS0 + player] = 0;
            header[H_LAST_NONCOMBAT_DAMAGE_RECEIVED0 + player] =
                header[H_NONCOMBAT_DAMAGE_RECEIVED0 + player];
            header[H_NONCOMBAT_DAMAGE_RECEIVED0 + player] = 0;
            header[H_LOYALTY_ACTIVATED0 + player] = 0;
            look_history[player] = 0;
            look_known[player] = LOOK_SCRY | LOOK_SURVEIL;
            header[H_LANDS_PLAYED0 + player] = 0;
        }
    }
    // Current-controller/turn-history statics change at this boundary,
    // including when no turn-cycle work or player input follows the reset.
    if (next_step == STEP_UNTAP && !recalculate_stats(header, objects, stats, effects, slots,
                                       subscriptions, false, definitions)) {
        return;
    }
    if (next_step == STEP_BEGIN_COMBAT || next_step == STEP_SECOND_MAIN ||
        next_step == STEP_UNTAP) {
        header[H_FIRST_DAMAGE_STARTED] = 0;
        header[H_COMBAT_HAD_ATTACKERS] = 0;
        for (int slot = 1; slot < slots; ++slot) {
            int *row = combat + slot * COMBAT_WORDS;
            for (int field = CB_ATTACKING; field < COMBAT_WORDS; ++field) {
                row[field] = 0;
            }
            if (next_step == STEP_UNTAP && row[CB_KNOWN] &&
                objects[slot * OBJECT_WORDS + F_CONTROLLER] == header[H_ACTIVE]) {
                row[CB_CONTROLLED_SINCE_START] = 1;
            }
        }
    }
    if (next_step == STEP_CLEANUP) {
        header[H_CLEANUP_STAGE] = 0;
        header[H_CLEANUP_PRIORITY] = 0;
    }
    header[H_TURN_STEP] = next_step;
    header[H_UNTAP_DONE] = 0;
    header[H_PRIORITY] = header[H_ACTIVE];
    header[H_PASSES] = 0;
    ++header[H_BOUNDARY_GROUP];
    for (int word = 0; word < EVENT_WORDS; ++word) {
        events[word] = 0;
    }
    events[E_KIND] = EV_PHASE_BEGAN;
    events[E_PLAYER] = header[H_ACTIVE];
    events[E_TURN_STEP] = next_step;
    events[E_TURN] = header[H_TURN];
    events[E_GROUP] = header[H_BOUNDARY_GROUP];
    header[H_EVENT] = 0;
    header[H_EVENT_COUNT] = 1;
    header[H_SCAN] = 0;
    // An imported draw root has already drawn; a newly entered draw step has
    // not. Root admission and step-entry work are distinct questions.
    bool needs_action = next_step == STEP_DRAW || next_step == STEP_DECLARE_ATTACKERS ||
                        next_step == STEP_UNTAP || next_step == STEP_DECLARE_BLOCKERS ||
                        next_step == STEP_FIRST_STRIKE_DAMAGE || next_step == STEP_COMBAT_DAMAGE;
    header[H_CONTINUATION] = next_step == STEP_CLEANUP ? CONT_CLEANUP
                             : needs_action            ? CONT_TURN_ACTION
                                                       : CONT_PLACE_TRIGGERS;
    header[H_MODE] = M_MATCH;
    trace(header, logs, T_EVENT, 0, 0, 0, EV_PHASE_BEGAN, next_step, header[H_BOUNDARY_GROUP],
        tracing);
}
