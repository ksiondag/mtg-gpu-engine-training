// Shared one-target profiles. Selection cardinality is independent of eligibility.
__device__ int target_profile(int filter) {
    if (filter == TARGET_FILTER_ACTIVATED_OR_TRIGGERED_ABILITY ||
        filter == TARGET_FILTER_ARTIFACT_OR_NONAURA_ENCHANTMENT) {
        return filter;
    }
    if ((filter & ~TARGET_FLAG_OPTIONAL) == TARGET_FILTER_LAND) {
        return TARGET_FILTER_LAND;
    }
    if ((filter & ~TARGET_FLAG_OPTIONAL) == TARGET_FILTER_OPPONENT_ARTIFACT_OR_CREATURE) {
        return TARGET_FILTER_OPPONENT_ARTIFACT_OR_CREATURE;
    }
    if (filter == TARGET_FILTER_CONTROLLED_CREATURE_OR_PLANESWALKER ||
        filter == TARGET_FILTER_ATTACKING_OR_BLOCKING_CREATURE ||
        filter == TARGET_FILTER_CREATURE_ATTACKED_THIS_TURN ||
        filter == TARGET_FILTER_OPPONENT_PERMANENT ||
        filter == TARGET_FILTER_OWN_GRAVEYARD_INSTANT_OR_SORCERY_CARD ||
        filter == TARGET_FILTER_NONCREATURE_SPELL ||
        filter == TARGET_FILTER_NONCREATURE_NONLAND_PERMANENT ||
        filter == TARGET_FILTER_SPELL_OR_CREATURE || filter == TARGET_FILTER_ARTIFACT_OR_CREATURE) {
        return filter;
    }
    if (!(filter & TARGET_PROFILE_ENCODING_LEGACY_BASE_MASK) &&
        (filter & TARGET_PROFILE_ENCODING_EXTENSION_TAG)) {
        return filter & TARGET_PROFILE_ENCODING_EXTENSION_MASK;
    }
    return filter &
           ~(TARGET_FLAG_LEGENDARY | TARGET_FLAG_NONLEGENDARY | TARGET_FLAG_OPTIONAL |
               TARGET_FLAG_COLOR_MASK | TARGET_FLAG_BOUND_MASK | TARGET_FLAG_BOUND_MAXIMUM |
               TARGET_FLAG_BOUND_TOUGHNESS | TARGET_FLAG_BOUND_POWER);
}

__device__ bool stack_spell_profile(int filter) {
    int profile = target_profile(filter);
    return profile == TARGET_FILTER_WHITE_OR_BLACK_SPELL || profile == TARGET_FILTER_SPELL ||
           profile == TARGET_FILTER_NONCREATURE_SPELL ||
           profile == TARGET_FILTER_SPELL_OR_CREATURE ||
           profile == TARGET_FILTER_CREATURE_OR_LEGENDARY_SPELL ||
           profile == TARGET_FILTER_TRIGGERED_ABILITY_OR_COLORLESS_SPELL ||
           profile == TARGET_FILTER_ACTIVATED_OR_TRIGGERED_ABILITY;
}

__device__ bool optional_target(int filter) {
    return filter && (filter & TARGET_FLAG_OPTIONAL);
}

__device__ bool no_target_selected(const int *frame) {
    return frame[FR_TARGET] == TARGET_SELECTION_NONE;
}

__device__ int target_player(int selection) {
    return selection == TARGET_SELECTION_PLAYER0   ? 0
           : selection == TARGET_SELECTION_PLAYER1 ? 1
                                                   : -1;
}

__device__ bool target_lifetime_matches(
    const int *objects, int selection, int incarnation, int slots) {
    return selection <= -4 ? incarnation == 0
           : target_player(selection) >= 0
               ? incarnation == 0
               : selection > 0 && selection < slots &&
                     objects[selection * OBJECT_WORDS + F_INCARNATION] == incarnation;
}

__device__ int graveyard_card_types(
    const int *object, const int *stats, const PublicCardTypesView &definitions) {
    return current_public_card_types(object, stats, definitions);
}

// Current same-lifetime observations take precedence over unchanged printed
// characteristics. Never reuse a battlefield face after a zone change.
__device__ int graveyard_card_mana_value(
    const int *object, const int *stats, const PublicCardTypesView &definitions) {
    if (stats && stats[STAT_INCARNATION] == object[F_INCARNATION] && stats[STAT_MANA_VALUE] >= 0) {
        return stats[STAT_MANA_VALUE];
    }
    if (object[F_DEFINITION] <= 0 || object[F_DEFINITION] != object[F_PRINTED_DEFINITION]) {
        return -1;
    }
    const int *printed =
        find_card_definition(definitions.rows, definitions.count, object[F_DEFINITION]);
    return printed ? printed[CARD_MANA_VALUE] : -1;
}

__device__ int legal_target(const int *item, const int *objects, int slot, int slots,
    const int *stats, const PublicCardTypesView &definitions, const StackTargetView &stack) {
    int raw_filter = item[FR_TARGET_FILTER];
    int filter = target_profile(raw_filter);
    bool land = filter == TARGET_FILTER_LAND;
    if (land) {
        if (raw_filter != TARGET_FILTER_LAND &&
            raw_filter != (TARGET_FILTER_LAND | TARGET_FLAG_OPTIONAL)) {
            return -2;
        }
        raw_filter = TARGET_FILTER_NONE;
    }
    if (filter == TARGET_FILTER_SPELL_OR_CREATURE) {
        if (slot > 0 && slot < slots && objects[slot * OBJECT_WORDS + F_ZONE] == Z_STACK) {
            return stack.header && stack.frames
                       ? legal_stack_spell_target(stack.header, objects, stack.frames, item, slot,
                             item[FR_TARGET_INCARNATION], slots, definitions, stats)
                       : -2;
        }
        // Reuse the ordinary battlefield-creature rules, including protection.
        filter = raw_filter = TARGET_FILTER_CREATURE;
    }
    if (filter == TARGET_FILTER_ACTIVATED_OR_TRIGGERED_ABILITY) {
        return raw_filter != filter ? -2
               : stack.header && stack.frames
                   ? legal_stack_spell_target(stack.header, objects, stack.frames, item, slot,
                         item[FR_TARGET_INCARNATION], slots, definitions, stats)
                   : -2;
    }
    bool any_graveyard = filter == TARGET_FILTER_ANY_GRAVEYARD_CARD;
    bool graveyard_spell = filter == TARGET_FILTER_OWN_GRAVEYARD_INSTANT_OR_SORCERY_CARD;
    if (graveyard_spell && raw_filter != filter) {
        return -2;
    }
    if (any_graveyard && raw_filter != TARGET_FILTER_ANY_GRAVEYARD_CARD &&
        raw_filter != (TARGET_FILTER_ANY_GRAVEYARD_CARD | TARGET_FLAG_OPTIONAL)) {
        return -2;
    }
    bool combat_creature = filter == TARGET_FILTER_ATTACKING_OR_BLOCKING_CREATURE;
    if (combat_creature && raw_filter != filter) {
        return -2;
    }
    bool attacked = filter == TARGET_FILTER_CREATURE_ATTACKED_THIS_TURN;
    if (attacked && raw_filter != filter) {
        return -2;
    }
    int required_colors = filter == TARGET_FILTER_CONTROLLED_CREATURE_OR_PLANESWALKER ||
                                  combat_creature || attacked ||
                                  filter == TARGET_FILTER_OPPONENT_PERMANENT ||
                                  filter == TARGET_FILTER_OPPONENT_ARTIFACT_OR_CREATURE
                              ? 0
                              : (raw_filter & TARGET_FLAG_COLOR_MASK) >> TARGET_FLAG_COLOR_SHIFT;
    bool exact_artifact_creature = filter == TARGET_FILTER_ARTIFACT_OR_CREATURE ||
                                   filter == TARGET_FILTER_OPPONENT_ARTIFACT_OR_CREATURE;
    bool exact_noncreature_nonland = filter == TARGET_FILTER_NONCREATURE_NONLAND_PERMANENT;
    bool power = !graveyard_spell && filter != TARGET_FILTER_NONCREATURE_SPELL &&
                 !exact_noncreature_nonland && !exact_artifact_creature &&
                 (raw_filter & TARGET_FLAG_BOUND_POWER) != 0;
    bool toughness = filter != TARGET_FILTER_ARTIFACT_OR_NONAURA_ENCHANTMENT &&
                     (raw_filter & TARGET_FLAG_BOUND_TOUGHNESS) != 0;
    bool extended_creature = filter == TARGET_FILTER_OWN_GRAVEYARD_CREATURE_CARD;
    bool legendary = !graveyard_spell && !extended_creature && !exact_artifact_creature &&
                     (raw_filter & TARGET_FLAG_LEGENDARY) != 0;
    bool nonlegendary = !graveyard_spell && !any_graveyard && !extended_creature &&
                        !exact_noncreature_nonland && (raw_filter & TARGET_FLAG_NONLEGENDARY) != 0;
    if (power && toughness) {
        return -2;
    }
    bool graveyard_card = any_graveyard || filter == TARGET_FILTER_OWN_GRAVEYARD_CARD;
    if ((power || toughness || ((legendary || nonlegendary) && !graveyard_card)) &&
        filter != TARGET_FILTER_CREATURE && filter != TARGET_FILTER_OTHER_FRIENDLY_CREATURE &&
        filter != TARGET_FILTER_OTHER_CONTROLLED_CREATURE &&
        filter != TARGET_FILTER_FRIENDLY_CREATURE &&
        filter != TARGET_FILTER_CREATURE_WITH_PLUS_COUNTER &&
        filter != TARGET_FILTER_CREATURE_WITH_FLYING && filter != TARGET_FILTER_OPPONENT_CREATURE &&
        filter != TARGET_FILTER_ARTIFACT_OR_ENCHANTMENT) {
        return -2;
    }
    if (required_colors &&
        (filter == TARGET_FILTER_NONE || stack_spell_profile(filter) ||
            filter == TARGET_FILTER_ANY_TARGET || filter == TARGET_FILTER_OPPONENT_PLAYER ||
            filter == TARGET_FILTER_PLAYER ||
            filter == TARGET_FILTER_OWN_GRAVEYARD_PERMANENT_CARD ||
            filter == TARGET_FILTER_OWN_GRAVEYARD_CREATURE_OR_PLANESWALKER_CARD ||
            filter == TARGET_FILTER_OWN_GRAVEYARD_OTHER_CREATURE_CARD ||
            filter == TARGET_FILTER_OWN_GRAVEYARD_CREATURE_CARD ||
            (filter == TARGET_FILTER_OWN_GRAVEYARD_CARD ||
                filter == TARGET_FILTER_OWN_GRAVEYARD_LAND_CARD))) {
        return -2; // Color clauses currently compose with battlefield-object profiles.
    }
    if (stack_spell_profile(filter)) {
        return stack.header && stack.frames
                   ? legal_stack_spell_target(stack.header, objects, stack.frames, item, slot,
                         item[FR_TARGET_INCARNATION], slots, definitions, stats)
                   : -2;
    }
    if (filter != TARGET_FILTER_OTHER_FRIENDLY_CREATURE &&
        filter != TARGET_FILTER_OTHER_CONTROLLED_CREATURE && filter != TARGET_FILTER_CREATURE &&
        filter != TARGET_FILTER_OTHER_NONLAND_PERMANENT &&
        filter != TARGET_FILTER_NONCREATURE_NONLAND_PERMANENT &&
        filter != TARGET_FILTER_ARTIFACT_OR_CREATURE &&
        filter != TARGET_FILTER_OPPONENT_ARTIFACT_OR_CREATURE &&
        filter != TARGET_FILTER_FRIENDLY_CREATURE &&
        filter != TARGET_FILTER_FRIENDLY_PLANESWALKER &&
        filter != TARGET_FILTER_OPPONENT_CREATURE_OR_PLANESWALKER &&
        filter != TARGET_FILTER_CREATURE_OR_PLANESWALKER &&
        filter != TARGET_FILTER_OTHER_CREATURE_OR_PLANESWALKER &&
        filter != TARGET_FILTER_ANY_TARGET &&
        filter != TARGET_FILTER_OWN_GRAVEYARD_PERMANENT_CARD &&
        filter != TARGET_FILTER_OWN_GRAVEYARD_CREATURE_OR_PLANESWALKER_CARD &&
        filter != TARGET_FILTER_OWN_GRAVEYARD_OTHER_CREATURE_CARD &&
        filter != TARGET_FILTER_OWN_GRAVEYARD_INSTANT_OR_SORCERY_CARD &&
        filter != TARGET_FILTER_OWN_GRAVEYARD_CREATURE_CARD &&
        filter != TARGET_FILTER_ANY_GRAVEYARD_CARD && filter != TARGET_FILTER_OWN_GRAVEYARD_CARD &&
        filter != TARGET_FILTER_OWN_GRAVEYARD_LAND_CARD &&
        filter != TARGET_FILTER_CREATURE_WITH_PLUS_COUNTER &&
        filter != TARGET_FILTER_OPPONENT_PLAYER && filter != TARGET_FILTER_PLAYER &&
        filter != TARGET_FILTER_CREATURE_WITH_FLYING && filter != TARGET_FILTER_OPPONENT_CREATURE &&
        filter != TARGET_FILTER_ARTIFACT_OR_ENCHANTMENT &&
        filter != TARGET_FILTER_ARTIFACT_OR_NONAURA_ENCHANTMENT &&
        filter != TARGET_FILTER_FRIENDLY_PERMANENT &&
        filter != TARGET_FILTER_OTHER_CONTROLLED_PERMANENT &&
        filter != TARGET_FILTER_OTHER_CONTROLLED_CREATURE_OR_PLANESWALKER &&
        filter != TARGET_FILTER_CONTROLLED_CREATURE_OR_PLANESWALKER &&
        filter != TARGET_FILTER_OPPONENT_NONLAND_PERMANENT &&
        filter != TARGET_FILTER_OPPONENT_PERMANENT && filter != TARGET_FILTER_ATTACKING_CREATURE &&
        filter != TARGET_FILTER_CREATURE_ENTERED_THIS_TURN && !attacked && !combat_creature &&
        !land) {
        return -2;
    }
    int player = target_player(slot);
    if (player >= 0) {
        if (filter == TARGET_FILTER_OPPONENT_PLAYER) {
            int controller = item[FR_CONTROLLER];
            if (controller < 0 || controller >= PLAYER_COUNT) {
                return -1;
            }
            return player != controller;
        }
        return filter == TARGET_FILTER_ANY_TARGET || filter == TARGET_FILTER_PLAYER;
    }
    if (filter == TARGET_FILTER_OPPONENT_PLAYER || filter == TARGET_FILTER_PLAYER) {
        return 0;
    }
    if (slot <= 0 || slot >= slots) {
        return 0;
    }
    const int *object = objects + slot * OBJECT_WORDS;
    if (graveyard_spell || any_graveyard || filter == TARGET_FILTER_OWN_GRAVEYARD_PERMANENT_CARD ||
        filter == TARGET_FILTER_OWN_GRAVEYARD_CREATURE_OR_PLANESWALKER_CARD ||
        filter == TARGET_FILTER_OWN_GRAVEYARD_OTHER_CREATURE_CARD ||
        filter == TARGET_FILTER_OWN_GRAVEYARD_CREATURE_CARD ||
        (filter == TARGET_FILTER_OWN_GRAVEYARD_CARD ||
            filter == TARGET_FILTER_OWN_GRAVEYARD_LAND_CARD)) {
        if (object[F_ZONE] < 0) {
            return -1;
        }
        if (object[F_ZONE] != Z_GRAVEYARD) {
            return 0;
        }
        // CR602.2b/601.2c: "another" excludes the activating source before
        // payment moves it away. This is object/lifetime identity, never a card ID.
        if (filter == TARGET_FILTER_OWN_GRAVEYARD_OTHER_CREATURE_CARD && slot == item[FR_SOURCE] &&
            object[F_INCARNATION] == item[FR_INCARNATION]) {
            return 0;
        }
        if (object[F_OWNER] < 0 || object[F_OWNER] >= PLAYER_COUNT) {
            return -1;
        }
        if ((filter == TARGET_FILTER_OWN_GRAVEYARD_CARD ||
                filter == TARGET_FILTER_OWN_GRAVEYARD_LAND_CARD) &&
            (item[FR_CONTROLLER] < 0 || item[FR_CONTROLLER] >= PLAYER_COUNT)) {
            return -1;
        }
        if (!any_graveyard && object[F_OWNER] != item[FR_CONTROLLER]) {
            return 0;
        }
        if (object[F_TOKEN] > 0 || object[F_SPELL_COPY] > 0) {
            return 0;
        }
        if (object[F_TOKEN] < 0 || object[F_SPELL_COPY] < 0) {
            return -1;
        }
        bool bounded =
            (item[FR_TARGET_FILTER] & (TARGET_FLAG_BOUND_MASK | TARGET_FLAG_BOUND_MAXIMUM)) != 0;
        if (bounded && filter != TARGET_FILTER_OWN_GRAVEYARD_CREATURE_OR_PLANESWALKER_CARD &&
            filter != TARGET_FILTER_OWN_GRAVEYARD_CREATURE_CARD) {
            return -2;
        }
        if (any_graveyard || filter == TARGET_FILTER_OWN_GRAVEYARD_CARD) {
            if (legendary || nonlegendary) {
                const int *current = stats ? stats + slot * STAT_WORDS : nullptr;
                int known = current && current[STAT_INCARNATION] == object[F_INCARNATION]
                                ? current[STAT_LEGENDARY]
                                : -1;
                if (known < 0 && object[F_DEFINITION] > 0 &&
                    object[F_DEFINITION] == object[F_PRINTED_DEFINITION]) {
                    const int *face = find_card_definition(
                        definitions.rows, definitions.count, object[F_DEFINITION]);
                    known = face ? face[CARD_LEGENDARY] : -1;
                }
                if (known < 0) {
                    return -1;
                }
                return (!legendary || known) && (!nonlegendary || !known);
            }
            return 1; // Cardness, ownership and current zone suffice without a supertype clause.
        }
        int types =
            graveyard_card_types(object, stats ? stats + slot * STAT_WORDS : nullptr, definitions);
        if (types < 0) {
            return -1;
        }
        if (graveyard_spell) {
            return (types & (TYPE_INSTANT | TYPE_SORCERY)) != 0;
        }
        if (filter == TARGET_FILTER_OWN_GRAVEYARD_LAND_CARD) {
            return (types & TYPE_LAND) != 0;
        }
        if (filter == TARGET_FILTER_OWN_GRAVEYARD_OTHER_CREATURE_CARD) {
            return (types & TYPE_CREATURE) != 0;
        }
        if (filter == TARGET_FILTER_OWN_GRAVEYARD_CREATURE_OR_PLANESWALKER_CARD ||
            extended_creature) {
            if (!(types &
                    (extended_creature ? TYPE_CREATURE : (TYPE_CREATURE | TYPE_PLANESWALKER)))) {
                return 0;
            }
            if (!bounded) {
                return 1;
            }
            int value = graveyard_card_mana_value(
                object, stats ? stats + slot * STAT_WORDS : nullptr, definitions);
            if (value < 0) {
                return -1;
            }
            int bound =
                (item[FR_TARGET_FILTER] & TARGET_FLAG_BOUND_MASK) >> TARGET_FLAG_BOUND_SHIFT;
            return item[FR_TARGET_FILTER] & TARGET_FLAG_BOUND_MAXIMUM ? value <= bound
                                                                      : value >= bound;
        }
        // CR 110.4a: Kindred alone and instant/sorcery are not permanent types.
        int permanent = TYPE_CREATURE | TYPE_LAND | TYPE_ARTIFACT | TYPE_ENCHANTMENT |
                        TYPE_PLANESWALKER | TYPE_BATTLE;
        return (types & permanent) != 0;
    }
    if (filter == TARGET_FILTER_OPPONENT_PERMANENT && object[F_ZONE] < 0) {
        return -1;
    }
    if (object[F_ZONE] != Z_BATTLEFIELD) {
        return 0;
    }
    if (filter == TARGET_FILTER_OPPONENT_CREATURE && object[F_CREATURE] == 0) {
        return 0;
    }
    if (combat_creature) {
        if (!stack.combat || !stack.header || !stack.header[H_COMBAT_KNOWN]) {
            return -1;
        }
        const int *combat = stack.combat + slot * COMBAT_WORDS;
        if (combat[CB_INCARNATION] != object[F_INCARNATION]) {
            return 0;
        }
        if (!combat[CB_KNOWN]) {
            return -1;
        }
        if (!combat[CB_ATTACKING] && !combat[CB_BLOCKING]) {
            return 0;
        }
    }
    if (filter == TARGET_FILTER_ATTACKING_CREATURE) {
        if (!stack.combat || !stack.header || !stack.header[H_COMBAT_KNOWN]) {
            return -1;
        }
        const int *combat = stack.combat + slot * COMBAT_WORDS;
        if (combat[CB_INCARNATION] != object[F_INCARNATION] || !combat[CB_ATTACKING]) {
            return 0;
        }
        if (!combat[CB_KNOWN] || object[F_CONTROLLER] < 0) {
            return -1;
        }
        if (object[F_CONTROLLER] != stack.header[H_ACTIVE]) {
            return 0;
        }
    }
    if (attacked) {
        if (object[F_CREATURE] == 0) {
            return 0;
        }
        if (!stack.header || !stack.turn_objects) {
            return -1;
        }
        const int *history = stack.turn_objects + slot * TURN_OBJECT_WORDS;
        if (history[TO_ATTACK_INCARNATION] != object[F_INCARNATION]) {
            return -1;
        }
        int last = history[TO_LAST_ATTACK_TURN];
        if (last < 0) {
            return history[TO_ATTACK_HISTORY_TURN] >= 0 &&
                           history[TO_ATTACK_HISTORY_TURN] < stack.header[H_TURN]
                       ? 0
                       : -1;
        }
        if (!last || last != stack.header[H_TURN]) {
            return 0;
        }
    }
    if (filter == TARGET_FILTER_CREATURE_ENTERED_THIS_TURN) {
        if (object[F_CREATURE] == 0) {
            return 0;
        }
        if (!stack.header || !stack.turn_objects) {
            return -1;
        }
        const int *history = stack.turn_objects + slot * TURN_OBJECT_WORDS;
        if (history[TO_ENTRY_INCARNATION] != object[F_INCARNATION]) {
            return -1;
        }
        if (history[TO_ENTRY_TURN] < 0) {
            return history[TO_ENTRY_HISTORY_TURN] >= 0 &&
                           history[TO_ENTRY_HISTORY_TURN] < stack.header[H_TURN]
                       ? 0
                       : -1;
        }
        if (history[TO_ENTRY_TURN] != stack.header[H_TURN]) {
            return 0;
        }
    }
    int color_eligibility = 1;
    if (required_colors) {
        int colors =
            current_public_colors(object, definitions, stats ? stats + slot * STAT_WORDS : nullptr);
        if (colors >= 0 && !(colors & required_colors)) {
            return 0;
        }
        color_eligibility = colors < 0 ? -1 : 1;
    }
    if (filter == TARGET_FILTER_CREATURE_WITH_PLUS_COUNTER) {
        if (object[F_CREATURE] == 0 || object[F_COUNTERS] == 0) {
            return 0;
        }
        if (object[F_COUNTERS] < 0) {
            return -1;
        }
    }
    if (filter == TARGET_FILTER_FRIENDLY_PLANESWALKER ||
        filter == TARGET_FILTER_FRIENDLY_CREATURE || filter == TARGET_FILTER_FRIENDLY_PERMANENT ||
        filter == TARGET_FILTER_OTHER_CONTROLLED_PERMANENT ||
        filter == TARGET_FILTER_OTHER_CONTROLLED_CREATURE_OR_PLANESWALKER ||
        filter == TARGET_FILTER_CONTROLLED_CREATURE_OR_PLANESWALKER) {
        if (object[F_CONTROLLER] < 0) {
            return -1;
        }
        if (object[F_CONTROLLER] != item[FR_CONTROLLER]) {
            return 0;
        }
    }
    if (filter == TARGET_FILTER_OPPONENT_PERMANENT &&
        (item[FR_CONTROLLER] < 0 || item[FR_CONTROLLER] >= PLAYER_COUNT ||
            object[F_CONTROLLER] >= PLAYER_COUNT)) {
        return -1;
    }
    if (filter == TARGET_FILTER_OPPONENT_CREATURE_OR_PLANESWALKER ||
        filter == TARGET_FILTER_OPPONENT_CREATURE ||
        filter == TARGET_FILTER_OPPONENT_ARTIFACT_OR_CREATURE ||
        filter == TARGET_FILTER_OPPONENT_NONLAND_PERMANENT ||
        filter == TARGET_FILTER_OPPONENT_PERMANENT) {
        if (object[F_CONTROLLER] < 0) {
            return -1;
        }
        if (object[F_CONTROLLER] == item[FR_CONTROLLER]) {
            return 0;
        }
    }
    if (filter == TARGET_FILTER_OTHER_CONTROLLED_CREATURE && object[F_CONTROLLER] < 0) {
        return -1;
    }
    bool self = slot == item[FR_SOURCE] && object[F_INCARNATION] == item[FR_INCARNATION];
    if (((filter == TARGET_FILTER_OTHER_FRIENDLY_CREATURE ||
             filter == TARGET_FILTER_OTHER_CONTROLLED_CREATURE ||
             filter == TARGET_FILTER_OTHER_CONTROLLED_PERMANENT ||
             filter == TARGET_FILTER_OTHER_CONTROLLED_CREATURE_OR_PLANESWALKER) &&
            (object[F_CONTROLLER] != item[FR_CONTROLLER] || self)) ||
        ((filter == TARGET_FILTER_OTHER_NONLAND_PERMANENT ||
             filter == TARGET_FILTER_OTHER_CREATURE_OR_PLANESWALKER) &&
            self)) {
        return 0;
    }
    const int *state = stats ? stats + slot * STAT_WORDS : nullptr;
    if (filter == TARGET_FILTER_CREATURE_WITH_FLYING) {
        if (object[F_CREATURE] == 0) {
            return 0;
        }
        if (!state || !current_keywords_known(state) ||
            state[STAT_INCARNATION] != object[F_INCARNATION]) {
            return -1;
        }
        if (!(state[STAT_KEYWORDS] & KW_FLYING)) {
            return 0;
        }
    }
    if (filter == TARGET_FILTER_ACTIVATED_OR_TRIGGERED_ABILITY ||
        filter == TARGET_FILTER_ARTIFACT_OR_NONAURA_ENCHANTMENT) {
        int legal = enchant_host_legal(objects, stats, slots, item[FR_SOURCE], slot, filter);
        if (legal != 1) {
            return legal;
        }
    } else if (filter == TARGET_FILTER_FRIENDLY_PLANESWALKER) {
        if (!state || state[STAT_INCARNATION] != object[F_INCARNATION] || state[STAT_TYPES] < 0) {
            return -1;
        }
        if (!(state[STAT_TYPES] & TYPE_PLANESWALKER)) {
            return 0;
        }
    } else if (filter == TARGET_FILTER_OTHER_CONTROLLED_CREATURE_OR_PLANESWALKER ||
               filter == TARGET_FILTER_CONTROLLED_CREATURE_OR_PLANESWALKER) {
        if (!state || state[STAT_INCARNATION] != object[F_INCARNATION] || state[STAT_TYPES] < 0) {
            return -1;
        }
        if (!(state[STAT_TYPES] & (TYPE_CREATURE | TYPE_PLANESWALKER))) {
            return 0;
        }
    } else if (filter == TARGET_FILTER_ARTIFACT_OR_ENCHANTMENT || exact_artifact_creature) {
        if (!state || state[STAT_INCARNATION] != object[F_INCARNATION] || state[STAT_TYPES] < 0) {
            return -1;
        }
        if (!(state[STAT_TYPES] &
                (TYPE_ARTIFACT | (exact_artifact_creature ? TYPE_CREATURE : TYPE_ENCHANTMENT)))) {
            return 0;
        }
    } else if (filter == TARGET_FILTER_OTHER_NONLAND_PERMANENT ||
               filter == TARGET_FILTER_OPPONENT_NONLAND_PERMANENT || exact_noncreature_nonland) {
        if (!state || state[STAT_INCARNATION] != object[F_INCARNATION] || state[STAT_TYPES] < 0) {
            return -1;
        }
        int types = state[STAT_TYPES];
        // CR 110.4c: a typeless object here is still a permanent.
        if (types & (TYPE_LAND | (exact_noncreature_nonland ? TYPE_CREATURE : 0))) {
            return 0;
        }
    } else if ((filter == TARGET_FILTER_OPPONENT_CREATURE_OR_PLANESWALKER ||
                   filter == TARGET_FILTER_CREATURE_OR_PLANESWALKER ||
                   filter == TARGET_FILTER_OTHER_CREATURE_OR_PLANESWALKER ||
                   filter == TARGET_FILTER_ANY_TARGET) &&
               object[F_CREATURE] != 1) {
        if (!state || state[STAT_INCARNATION] != object[F_INCARNATION] || state[STAT_TYPES] < 0) {
            return -1;
        }
        int allowed = TYPE_PLANESWALKER | (filter == TARGET_FILTER_ANY_TARGET ? TYPE_BATTLE : 0);
        if (!(state[STAT_TYPES] & allowed)) {
            return 0;
        }
    } else if (land) {
        if (!state || state[STAT_INCARNATION] != object[F_INCARNATION] || state[STAT_TYPES] < 0) {
            return -1;
        }
        if (!(state[STAT_TYPES] & TYPE_LAND)) {
            return 0;
        }
    } else if (filter != TARGET_FILTER_OPPONENT_PERMANENT &&
               filter != TARGET_FILTER_FRIENDLY_PERMANENT &&
               filter != TARGET_FILTER_OTHER_CONTROLLED_PERMANENT && object[F_CREATURE] != 1) {
        return object[F_CREATURE] < 0 ? -1 : 0;
    }
    if (legendary || nonlegendary) {
        if (!state || state[STAT_INCARNATION] != object[F_INCARNATION] ||
            state[STAT_LEGENDARY] < 0) {
            return -1;
        }
        if ((legendary && !state[STAT_LEGENDARY]) || (nonlegendary && state[STAT_LEGENDARY])) {
            return 0;
        }
    }
    int bound = (raw_filter & TARGET_FLAG_BOUND_MASK) >> TARGET_FLAG_BOUND_SHIFT;
    bool maximum = (raw_filter & TARGET_FLAG_BOUND_MAXIMUM) != 0;
    if (maximum || bound || toughness || power) {
        if (!state || state[STAT_INCARNATION] != object[F_INCARNATION] ||
            ((power || toughness) ? !current_pt_known(state) : state[STAT_MANA_VALUE] < 0)) {
            return -1;
        }
        int value = power       ? state[STAT_POWER]
                    : toughness ? state[STAT_TOUGHNESS]
                                : state[STAT_MANA_VALUE];
        if (maximum ? value > bound : value < bound) {
            return 0;
        }
    }
    // Preserve the older friendly-creature profile's admission scope. Current
    // creature and nonland profiles share the full known shroud/hexproof check.
    if (filter != TARGET_FILTER_OTHER_FRIENDLY_CREATURE) {
        if (!state || !current_keywords_known(state) ||
            state[STAT_INCARNATION] != object[F_INCARNATION]) {
            return -1;
        }
        if ((state[STAT_KEYWORDS] & KW_SHROUD) ||
            ((state[STAT_KEYWORDS] & KW_HEXPROOF) && object[F_CONTROLLER] != item[FR_CONTROLLER])) {
            return 0;
        }
    }
    return color_eligibility;
}

// Canonical roles survive the temporary primary alias used by effect bodies.
__device__ int target_role_word(const int *frame, int role, int field) {
    int active = frame[FR_ACTIVE_TARGET_ROLE];
    int storage = role == active ? 0 : role == 0 ? active : role;
    if (!storage) {
        return field;
    }
    if (storage == 1) {
        return field == FR_TARGET_FILTER        ? FR_SECONDARY_TARGET_FILTER
               : field == FR_TARGET             ? FR_SECONDARY_TARGET
               : field == FR_TARGET_INCARNATION ? FR_SECONDARY_TARGET_INCARNATION
                                                : FR_SECONDARY_RELATED_STACK_INSTANCE;
    }
    int offset = field == FR_TARGET_FILTER        ? 0
                 : field == FR_TARGET             ? 1
                 : field == FR_TARGET_INCARNATION ? 2
                                                  : 3;
    return FR_THIRD_TARGET_FILTER + (storage - 2) * 4 + offset;
}

__device__ int announcement_target_word(int role, bool incarnation) {
    return role == 0   ? (incarnation ? ANN_TARGET_INCARNATION : ANN_TARGET)
           : role == 1 ? (incarnation ? ANN_SECONDARY_TARGET_INCARNATION : ANN_SECONDARY_TARGET)
                       : ANN_THIRD_TARGET + (role - 2) * 2 + int(incarnation);
}

__device__ int spell_mode_target_filter(const int *mode, int role) {
    return role == 0   ? mode[SPELL_MODE_TARGET_FILTER]
           : role == 1 ? mode[SPELL_MODE_SECONDARY_TARGET_FILTER]
                       : mode[SPELL_MODE_THIRD_TARGET_FILTER + role - 2];
}

__device__ void select_target_role(int *frame, int role) {
    const int fields[4] = {
        FR_TARGET_FILTER, FR_TARGET, FR_TARGET_INCARNATION, FR_RELATED_STACK_INSTANCE};
    int previous = frame[FR_ACTIVE_TARGET_ROLE];
    for (int pass = 0; pass < 2; ++pass) {
        int selected = pass ? role : previous;
        frame[FR_ACTIVE_TARGET_ROLE] = 0;
        if (!selected) {
            continue;
        }
        for (int field : fields) {
            int word = target_role_word(frame, selected, field);
            int saved = frame[field];
            frame[field] = frame[word];
            frame[word] = saved;
        }
    }
    frame[FR_ACTIVE_TARGET_ROLE] = role;
}

__device__ void target_role_frame(const int *frame, int role, int *borrowed) {
    for (int word = 0; word < FRAME_WORDS; ++word) {
        borrowed[word] = frame[word];
    }
    const int fields[4] = {
        FR_TARGET_FILTER, FR_TARGET, FR_TARGET_INCARNATION, FR_RELATED_STACK_INSTANCE};
    for (int field : fields) {
        borrowed[field] = frame[target_role_word(frame, role, field)];
    }
}

__device__ int pending_target_role(const int *frame) {
    for (int role = 0; role < TARGET_ROLES; ++role) {
        if (frame[target_role_word(frame, role, FR_TARGET_FILTER)] &&
            !frame[target_role_word(frame, role, FR_TARGET)]) {
            return role;
        }
    }
    return -1;
}

// CR 115.3 / 700.2: separate optional target groups, including multitype
// matching. A physical card can fill one selected group only.
__device__ int target_set_type(int group) {
    const int types[8] = {TYPE_ARTIFACT, TYPE_BATTLE, TYPE_CREATURE, TYPE_ENCHANTMENT, TYPE_INSTANT,
        TYPE_KINDRED, TYPE_PLANESWALKER, TYPE_SORCERY};
    return group >= 0 && group < 8 ? types[group] : 0;
}

__device__ bool target_set_pending(const int *frame) {
    return frame[FR_TARGET_SET_TYPES] && frame[FR_TARGET_SET_CURSOR] < 8;
}

__device__ int legal_card_type_target(const int *frame, int group, const int *objects, int slot,
    int slots, const int *stats, const PublicCardTypesView &definitions, bool selecting) {
    int type = target_set_type(group);
    if (!(type & frame[FR_TARGET_SET_TYPES]) || slot <= 0 || slot >= slots) {
        return 0;
    }
    const int *object = objects + slot * OBJECT_WORDS;
    if (object[F_ZONE] != Z_GRAVEYARD || object[F_TOKEN] > 0 ||
        object[F_SPELL_COPY] > COPY_KIND_NONE ||
        (object[F_OWNER] >= 0 && object[F_OWNER] != frame[FR_CONTROLLER])) {
        return 0;
    }
    if (selecting) {
        for (int prior = 0; prior < 8; ++prior) {
            if (frame[FR_TARGET_SET_0_SLOT + prior * 2] == slot) {
                return 0;
            }
        }
    }
    int types = graveyard_card_types(object, stats + slot * STAT_WORDS, definitions);
    if (types >= 0 && ((types & TYPE_LAND) || !(types & type))) {
        return 0;
    }
    if (types < 0 || object[F_OWNER] < 0 || object[F_TOKEN] < 0 || object[F_SPELL_COPY] < 0) {
        return -1;
    }
    return 1;
}
