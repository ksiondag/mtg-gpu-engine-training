// Scoped SBA consumer of the maintained current-trait service.
__device__ int current_subtype_matches(const int *object, const int *stat, int subtype);

// State-based actions and cleanup use the shared characteristic service.
// CR704.5i exception: query the pre-action world, independently of the
// recipient's own abilities. Other simultaneous SBA reasons still apply.
__device__ int zero_loyalty_prohibited(const ActionState &world, int recipient) {
    const int *object = world.objects + recipient * OBJECT_WORDS;
    bool unknown = false;
    for (int index = 0; index < world.header[H_SUBSCRIPTION_COUNT]; ++index) {
        const int *rule = world.subscriptions + index * SUB_WORDS;
        if (rule[SUB_STATIC_RULE] != STATIC_CONTROLLED_PLANESWALKERS_KEEP_ZERO_LOYALTY ||
            rule[SUB_ENABLED] == 0) {
            continue;
        }
        int slot = rule[SUB_SOURCE];
        if (slot <= 0 || slot >= world.slots) {
            fail(world.header, ERR_PROGRAM);
            return -1;
        }
        const int *source = world.objects + slot * OBJECT_WORDS;
        if ((source[F_ZONE] >= 0 && source[F_ZONE] != Z_BATTLEFIELD) ||
            (source[F_INCARNATION] >= 0 && rule[SUB_INCARNATION] >= 0 &&
                source[F_INCARNATION] != rule[SUB_INCARNATION]) ||
            (source[F_DEFINITION] >= 0 && source[F_DEFINITION] != rule[SUB_DEFINITION]) ||
            (source[F_CONTROLLER] >= 0 && object[F_CONTROLLER] >= 0 &&
                source[F_CONTROLLER] != object[F_CONTROLLER]) ||
            ability_loss_timestamp(world.source_info->effects, world.objects, world.subscriptions,
                world.header[H_SUBSCRIPTION_COUNT], slot, world.slots)) {
            continue;
        }
        if (source[F_ZONE] < 0 || source[F_INCARNATION] < 0 || rule[SUB_INCARNATION] < 0 ||
            source[F_DEFINITION] < 0 || source[F_CONTROLLER] < 0 ||
            source[F_CONTROLLER] >= PLAYER_COUNT || object[F_CONTROLLER] < 0 ||
            object[F_CONTROLLER] >= PLAYER_COUNT || rule[SUB_ENABLED] < 0) {
            unknown = true;
            continue;
        }
        return 1;
    }
    if (unknown) {
        fail(world.header, ERR_UNKNOWN);
        return -1;
    }
    return 0;
}

__device__ void finish_known_losses(int *header, int losses, int *logs, bool tracing) {
    header[H_WINNER] = losses == 3 ? 2 : losses & 1 ? 1 : 0;
    header[H_MODE] = M_FINISHED;
    trace(header, logs, T_GAME_OVER, 0, 0, 0, header[H_WINNER], losses, header[H_BOUNDARY_GROUP],
        tracing);
}

__device__ void stabilize(int *header, int *objects, int *subscriptions, int *events, int *pending,
    int *stack, int *mana, int *stats, int *effects, int *look_history, int *target_options,
    int *combat, int slots, int *logs, bool tracing, const SourceInfoState &source_info,
    int *look_known, int *turn_objects, int *restricted_mana, const ActionState &actions) {
    if (!refresh_expired_copy_layers(actions)) {
        return;
    }
    refresh_combat_membership(
        header, objects, combat, slots, {source_info.definitions, source_info.definition_count});
    if (header[H_MODE] == M_ERROR) {
        return;
    }
    // CR 704.5a/b and 104.4a: check known life and failed draws together,
    // only after the complete resolving spell/ability or turn action finishes.
    int losses = header[H_FAILED_DRAW];
    for (int player = 0; player < PLAYER_COUNT; ++player) {
        if (((header[H_LIFE_KNOWN] & (1 << player)) && header[H_LIFE0 + player] <= 0) ||
            header[H_PLAYER_COUNTER0_POISON + player * 5] >= 10) {
            losses |= 1 << player;
        }
    }
    if (losses && header[H_LIFE_KNOWN] != 3) {
        fail(header, ERR_UNKNOWN);
        return;
    }
    // CR 704.5d/e: tokens and copies cease at a state-based check,
    // never merely because an event group within resolution has finished.
    for (int slot = 1; slot < slots; ++slot) {
        const int *object = objects + slot * OBJECT_WORDS;
        if (!object_ceases_at_sba(objects, turn_objects, slot, slots)) {
            continue;
        }
        if (object[F_INCARNATION] == 2147483647) {
            fail(header, ERR_CAPACITY);
            return;
        }
        if (object[F_ZONE] == Z_LIBRARY) {
            if (!require_single_library_bank(header, object[F_OWNER])) {
                return;
            }
            LibraryView library;
            if (object[F_OWNER] < 0 || object[F_OWNER] >= PLAYER_COUNT) {
                fail(header, ERR_UNKNOWN);
                return;
            }
            if (!inspect_library(header, objects, turn_objects, slots, object[F_OWNER], library)) {
                return;
            }
        }
    }
    for (int slot = 1; slot < slots; ++slot) {
        int *object = objects + slot * OBJECT_WORDS;
        if (object_ceases_at_sba(objects, turn_objects, slot, slots)) {
            if (object[F_ZONE] == Z_LIBRARY) {
                int rank = turn_objects[slot * TURN_OBJECT_WORDS + TO_LIBRARY_RANK];
                if (rank >= 0) {
                    remove_known_library_position(
                        objects, turn_objects, slots, object[F_OWNER], slot, rank);
                } else {
                    LibraryView library;
                    if (!inspect_library(
                            header, objects, turn_objects, slots, object[F_OWNER], library)) {
                        return;
                    }
                    remove_unknown_library_position(
                        objects, turn_objects, slots, object[F_OWNER], slot, library.count);
                }
            }
            object[F_ZONE] = Z_VOID;
            ++object[F_INCARNATION];
        }
    }
    if (!recalculate_stats(header, objects, stats, effects, slots, subscriptions, false,
            {actions.definitions, actions.definition_count, actions.colors,
                actions.search_definitions, actions.search_definition_count})) {
        return;
    }
    if (!refresh_equipment_links(header, objects, slots, source_info.definitions,
            source_info.definition_count, turn_objects)) {
        return;
    }
    int count = 0;
    // Decide the complete simultaneous death group before moving its members.
    for (int slot = 1; slot < slots; ++slot) {
        const int *object = objects + slot * OBJECT_WORDS;
        int *state = stats + slot * STAT_WORDS;
        state[STAT_STATE_BASED_DEATH] = 0;
        if (object[F_ZONE] != Z_BATTLEFIELD) {
            continue;
        }
        // CR 704.5i: zero loyalty is not destruction and ignores indestructible.
        const int *definition = find_card_definition(
            source_info.definitions, source_info.definition_count, object[F_DEFINITION]);
        // A known current non-Aura no longer has Aura attachment SBAs.
        // Unknown current subtype retains this scoped service's prior behavior.
        if (definition && definition[CARD_ENCHANT_FILTER] &&
            current_subtype_matches(object, state, SUBTYPE_AURA) != 0) {
            int link = equipment_link_state(objects, slots, slot);
            int host = link == 0 && object[F_ATTACHED]
                           ? aura_entry_host(actions, slot, object[F_ATTACHED])
                           : 0;
            if (host < 0) {
                fail(header, host == -2 ? ERR_UNSUPPORTED : ERR_UNKNOWN);
                return;
            }
            if (link < 0) {
                fail(header, ERR_UNKNOWN);
                return;
            }
            bool invalid = !object[F_ATTACHED] || link == 1 || host == 0;
            state[STAT_STATE_BASED_DEATH] = invalid;
            count += invalid;
            continue;
        }
        const bool walker = state[STAT_TYPES] >= 0
                                ? (state[STAT_TYPES] & TYPE_PLANESWALKER) != 0
                                : definition && definition[CARD_KIND] == CARD_KIND_PLANESWALKER;
        // Older scoped roots retain unavailable loyalty; never infer zero.
        if (object[F_CREATURE] == 1) {
            if (state[STAT_DEATHTOUCH_DAMAGE] < 0 || state[STAT_DEATHTOUCH_DAMAGE] > 1 ||
                (!current_pt_known(state) && state[STAT_DEATHTOUCH_DAMAGE])) {
                fail(header, ERR_UNKNOWN);
                return;
            }
            if (current_pt_known(state)) {
                if (object[F_DAMAGE] < 0) {
                    fail(header, ERR_UNKNOWN);
                    return;
                }
                bool zero = state[STAT_TOUGHNESS] <= 0;
                bool lethal = object[F_DAMAGE] > 0 && object[F_DAMAGE] >= state[STAT_TOUGHNESS];
                bool destruction = lethal || state[STAT_DEATHTOUCH_DAMAGE];
                int indestructible = current_indestructible(state);
                if (!zero && destruction && indestructible < 0) {
                    fail(header, ERR_UNKNOWN);
                    return;
                }
                state[STAT_STATE_BASED_DEATH] = zero || (destruction && !indestructible);
            }
        }
        // A certain independent death needs no facts about this prohibition.
        if (!state[STAT_STATE_BASED_DEATH] && walker && object[F_LOYALTY] == 0) {
            int prohibited = zero_loyalty_prohibited(actions, slot);
            if (prohibited < 0) {
                return;
            }
            state[STAT_STATE_BASED_DEATH] = !prohibited;
        }
        count += state[STAT_STATE_BASED_DEATH];
    }
    if (!losses && !prepare_legend_state_actions(actions)) {
        return;
    }
    header[H_LEGEND_SBA_ACTIVE] = 0;
    count = 0;
    for (int slot = 1; slot < slots; ++slot) {
        count += stats[slot * STAT_WORDS + STAT_STATE_BASED_DEATH] != 0;
    }
    if (count > EVENTS || (count && header[H_BOUNDARY_GROUP] == 2147483647)) {
        fail(header, ERR_CAPACITY);
        return;
    }
    int needed_facts = 0;
    for (int slot = 1; slot < slots; ++slot) {
        if (stats[slot * STAT_WORDS + STAT_STATE_BASED_DEATH]) {
            if (!validate_zone_movement(
                    header, objects + slot * OBJECT_WORDS, Z_GRAVEYARD, &source_info)) {
                return;
            }
            needed_facts += required_departure_facts(source_info, slot);
        }
    }
    if (!preflight_source_fact_space(source_info, needed_facts)) {
        return;
    }
    // Consume damage history once the complete check has succeeded, including
    // indestructible survivors. It is not damage marked until cleanup.
    for (int slot = 1; slot < slots; ++slot) {
        stats[slot * STAT_WORDS + STAT_DEATHTOUCH_DAMAGE] = 0;
    }
    // CR 704.7: a dying object's LKI is its state before simultaneous SBAs,
    // including counters that CR 704.5q removes in this same check.
    for (int slot = 1; slot < slots; ++slot) {
        if (stats[slot * STAT_WORDS + STAT_STATE_BASED_DEATH] &&
            !retain_departing_source(source_info, slot)) {
            return;
        }
    }
    // CR 704.5q: remove matching +1/+1 and -1/-1 counters simultaneously.
    // Their net characteristic contribution is unchanged. Unknown counts stay
    // unknown; an older scoped root does not establish an absent counter.
    for (int slot = 1; slot < slots; ++slot) {
        int *object = objects + slot * OBJECT_WORDS;
        if (object[F_ZONE] == Z_BATTLEFIELD && object[F_COUNTERS] > 0 &&
            object[F_MINUS_COUNTERS] > 0) {
            int removed = min(object[F_COUNTERS], object[F_MINUS_COUNTERS]);
            object[F_COUNTERS] -= removed;
            object[F_MINUS_COUNTERS] -= removed;
        }
    }
    if (count) {
        header[H_EVENT_COUNT] = 0;
        ++header[H_BOUNDARY_GROUP];
        for (int slot = 1; slot < slots; ++slot) {
            if (stats[slot * STAT_WORDS + STAT_STATE_BASED_DEATH]) {
                int *event = events + header[H_EVENT_COUNT]++ * EVENT_WORDS;
                capture_zone_movement(header, event, objects + slot * OBJECT_WORDS, slot,
                    Z_GRAVEYARD, header[H_BOUNDARY_GROUP], &source_info);
            }
        }
        for (int index = 0; index < header[H_EVENT_COUNT]; ++index) {
            commit_zone_movement(header, objects, events + index * EVENT_WORDS, logs, tracing);
        }
        if (header[H_TURN_STEP] == STEP_CLEANUP) {
            header[H_CLEANUP_PRIORITY] = 1;
        }
        header[H_EVENT] = 0;
        header[H_SCAN] = 0;
        header[H_CONTINUATION] = CONT_PLACE_TRIGGERS;
        if (header[H_MODE] != M_ERROR && losses) {
            // CR704.3: known creature departures and player loss are one SBA
            // event. The game ends before their triggers can go on the stack.
            finish_known_losses(header, losses, logs, tracing);
        } else if (header[H_MODE] != M_ERROR) {
            header[H_MODE] = M_MATCH;
        }
        return;
    }
    if (losses) {
        finish_known_losses(header, losses, logs, tracing);
        return;
    }
    if (header[H_TURN_STEP] == STEP_CLEANUP && header[H_CLEANUP_STAGE] == 1) {
        if (!header[H_PENDING_COUNT] && !header[H_CLEANUP_PRIORITY]) {
            header[H_CLEANUP_STAGE] = 0;
            advance_boundary(header, objects, stats, effects, combat, slots, events, mana,
                look_history, logs, tracing, look_known, subscriptions, restricted_mana,
                {actions.definitions, actions.definition_count, actions.colors,
                    actions.search_definitions, actions.search_definition_count},
                actions.mana_observer);
            return;
        }
        header[H_CLEANUP_STAGE] = 2;
    }
    place_or_order(header, objects, pending, stack, target_options, slots, logs, tracing, stats,
        {source_info.definitions, source_info.definition_count, source_info.colors}, true, combat,
        turn_objects);
}

__device__ void cleanup(int *header, int *objects, int *effects, int slots, int *logs, bool tracing,
    int *subscriptions) {
    int hand_count = 0;
    for (int slot = 1; slot < slots; ++slot) {
        const int *object = objects + slot * OBJECT_WORDS;
        hand_count += object[F_ZONE] == Z_HAND && object[F_OWNER] == header[H_ACTIVE];
    }
    int limit = header[H_TURN_CYCLE] ? player_maximum_hand_size(effects, header, objects,
                                           subscriptions, slots, header[H_ACTIVE])
                                     : 7;
    if (header[H_MODE] == M_ERROR) {
        return;
    }
    if (limit >= 0 && hand_count > limit) {
        // Discard is the preceding service (CR 514.1). Do not expire effects
        // before the complete discard choice has been committed.
        header[H_MODE] = M_TURN_ACTION;
        return;
    }
    for (int index = 0; index < EFFECTS; ++index) {
        int *effect = effects + index * EFFECT_WORDS;
        if (effect[FX_ACTIVE] && effect[FX_KIND] != FX_KIND_PROTECTED_STACK_SPELL &&
            effect[FX_KIND] != FX_KIND_LINKED_EXILE_CARD &&
            effect[FX_KIND] != FX_KIND_EXILE_CAST_PERMISSION &&
            effect[FX_KIND] != FX_KIND_LINKED_LAND_MANA &&
            effect[FX_KIND] != FX_KIND_ADDITIVE_UNTIL_NEXT_TURN &&
            effect[FX_KIND] != FX_KIND_PENDING_ATTACK_RECIPIENT &&
            effect[FX_TURN] <= header[H_TURN]) {
            effect[FX_ACTIVE] = effect[FX_KIND] == FX_KIND_COPY_UNTIL_END ? 2 : 0;
        }
    }
    for (int index = 0; index < header[H_SUBSCRIPTION_COUNT]; ++index) {
        int *row = subscriptions + index * SUB_WORDS;
        if (row[SUB_SOURCE_BINDING] == BIND_DELAYED_SOURCE_COMBAT_DRAW &&
            row[SUB_HISTORY_TURN] <= header[H_TURN]) {
            row[SUB_ACTIVE] = row[SUB_ENABLED] = 0;
        }
    }
    header[H_LOYALTY_INSTANT_SUBTYPES0] = 0;
    header[H_LOYALTY_INSTANT_SUBTYPES1] = 0;
    expire_land_permissions(header);
    expire_exile_play_permissions(header);
    // CR 514.2: ending effects and removing damage are one simultaneous action,
    // with no state-based check between them.
    for (int slot = 1; slot < slots; ++slot) {
        if (objects[slot * OBJECT_WORDS + F_ZONE] == Z_BATTLEFIELD) {
            objects[slot * OBJECT_WORDS + F_DAMAGE] = 0;
        }
    }
    header[H_CLEANUP_STAGE] = 1;
    header[H_CLEANUP_PRIORITY] = header[H_PENDING_COUNT] != 0;
    trace(header, logs, T_CLEANUP, 0, 0, 0, header[H_TURN], 0, header[H_BOUNDARY_GROUP], tracing);
    if (header[H_MODE] != M_ERROR) {
        header[H_MODE] = M_STABILIZE;
    }
}
