// CR110.4a/400.3: relevant unknowns fail closed; definite exclusions do not
// require unrelated private/cardness facts. A metadata row is not entry support.
__device__ int graveyard_nonland_permanent_card(const ActionState &state, int slot, int player) {
    const int *object = state.objects + slot * OBJECT_WORDS;
    if ((object[F_ZONE] >= 0 && object[F_ZONE] != Z_GRAVEYARD) ||
        (object[F_OWNER] >= 0 && object[F_OWNER] != player) || object[F_TOKEN] == 1 ||
        object[F_SPELL_COPY] > 0) {
        return 0;
    }
    int types = public_card_types_with_search_metadata(state, slot);
    const int permanent =
        TYPE_ARTIFACT | TYPE_BATTLE | TYPE_CREATURE | TYPE_ENCHANTMENT | TYPE_PLANESWALKER;
    if (types >= 0 && ((types & TYPE_LAND) || !(types & permanent))) {
        return 0;
    }
    if (object[F_ZONE] < 0 || object[F_OWNER] < 0 || object[F_TOKEN] != 0 ||
        object[F_SPELL_COPY] != 0 || object[F_INCARNATION] < 0 || types < 0) {
        return -1;
    }
    return 1;
}

// Only answer/lifetime bookkeeping survives a suspension. Native entry plans
// are reconstructed after choices while the pre-entry gameplay world is intact.
__device__ bool effect_return_graveyard_nonland_permanents(const EffectState &state) {
    const ActionState &actions = *state.actions;
    int *header = state.header;
    const int *frame = state.stack + (header[H_STACK_COUNT] - 1) * FRAME_WORDS;
    int player = frame[FR_CONTROLLER];
    if (player < 0 || player >= PLAYER_COUNT) {
        fail(header, ERR_UNKNOWN);
        return false;
    }
    bool active =
        header[H_ENTRY_PLAN_FRAME] == frame[FR_INSTANCE] && header[H_ENTRY_PLAN_PC] == header[H_PC];
    if (!active) {
        // Inventory the whole eligible set before opening any choice.
        for (int slot = 1; slot < state.slots; ++slot) {
            int member = graveyard_nonland_permanent_card(actions, slot, player);
            if (member < 0) {
                fail(header, ERR_UNKNOWN);
                return false;
            }
            const int *object = state.objects + slot * OBJECT_WORDS;
            if (member && object[F_INCARNATION] >= 2147483646) {
                fail(header, ERR_CAPACITY);
                return false;
            }
            if (member) {
                const int *definition = card_definition(actions, object[F_DEFINITION]);
                if (!definition || !entry_permanent_kind(definition[CARD_KIND]) ||
                    definition[CARD_ENTRY_COLOR_CHOICE] || definition[CARD_TOKEN]) {
                    fail(header, ERR_UNSUPPORTED);
                    return false;
                }
            }
        }
        for (int slot = 1; slot < state.slots; ++slot) {
            int *plan = actions.turn_objects + slot * TURN_OBJECT_WORDS;
            plan[TO_ENTRY_PLAN_LIFETIME] =
                graveyard_nonland_permanent_card(actions, slot, player)
                    ? state.objects[slot * OBJECT_WORDS + F_INCARNATION] + 1
                    : 0;
            plan[TO_ENTRY_PLAN_HOST] = plan[TO_ENTRY_PLAN_HOST_LIFETIME] = 0;
        }
        header[H_ENTRY_PLAN_FRAME] = frame[FR_INSTANCE];
        header[H_ENTRY_PLAN_PC] = header[H_PC];
    }
    // No gameplay transition/priority occurs between these untargeted choices.
    for (int slot = 1; slot < state.slots; ++slot) {
        int *plan = actions.turn_objects + slot * TURN_OBJECT_WORDS;
        if (!plan[TO_ENTRY_PLAN_LIFETIME]) {
            continue;
        }
        const int *object = state.objects + slot * OBJECT_WORDS;
        if (object[F_INCARNATION] + 1 != plan[TO_ENTRY_PLAN_LIFETIME] ||
            graveyard_nonland_permanent_card(actions, slot, player) != 1) {
            fail(header, ERR_STALE);
            return false;
        }
        const int *definition = card_definition(actions, object[F_DEFINITION]);
        if (definition[CARD_ENCHANT_FILTER] && !plan[TO_ENTRY_PLAN_HOST]) {
            int host = choose_resolution_object(
                actions, OBJECT_CHOICE_FILTER_AURA_ENTRY_HOST, slot, player, frame[FR_INSTANCE]);
            if (header[H_MODE] == M_OBJECT_CHOICE || host < 0) {
                return false;
            }
            // CR303.4g is a real rules omission: no legal host means stay put.
            plan[TO_ENTRY_PLAN_HOST] = host ? host : -1;
            plan[TO_ENTRY_PLAN_HOST_LIFETIME] =
                host ? state.objects[host * OBJECT_WORDS + F_INCARNATION] : 0;
        }
    }
    int selected[EVENTS], controllers[EVENTS], count = 0;
    EntryAttachment attachments[EVENTS];
    PreparedPermanentEntry entries[EVENTS];
    EntryReservations reservations = {};
    for (int slot = 1; slot < state.slots; ++slot) {
        const int *plan = actions.turn_objects + slot * TURN_OBJECT_WORDS;
        if (!plan[TO_ENTRY_PLAN_LIFETIME] || plan[TO_ENTRY_PLAN_HOST] < 0) {
            continue;
        }
        if (count == EVENTS) {
            fail(header, ERR_CAPACITY);
            return false;
        }
        selected[count] = slot;
        controllers[count] = player;
        attachments[count] = {plan[TO_ENTRY_PLAN_HOST], plan[TO_ENTRY_PLAN_HOST_LIFETIME]};
        ++count;
    }
    if (!prepare_ordinary_entry_group(
            actions, selected, controllers, count, entries, EVENTS, reservations, attachments) ||
        !commit_ordinary_entry_group(actions, state.effects, entries, count, reservations,
            frame[FR_INSTANCE], CONT_RESOLVE_EFFECT)) {
        return false;
    }
    header[H_ENTRY_PLAN_FRAME] = header[H_ENTRY_PLAN_PC] = 0;
    header[H_VALUE] = count;
    return true;
}
