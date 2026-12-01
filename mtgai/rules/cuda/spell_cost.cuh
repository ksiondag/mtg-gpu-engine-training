// Intrinsic conditions query current characteristics before the total is locked.
// An existential positive witness suffices despite unrelated unknown objects.
__device__ bool spell_cost_condition(
    const ActionState &state, int player, int condition, bool &applies) {
    applies = false;
    if (condition == SPELL_COST_CONDITION_NONCREATURE_CAST_THIS_TURN) {
        int history = state.header[H_NONCREATURE_CASTS0 + player];
        if (history < 0) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
        applies = history > 0;
        return true;
    }
    if (condition != SPELL_COST_CONDITION_CONTROLLED_LEGENDARY_CREATURE) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    bool unknown = false;
    for (int slot = 1; slot < state.slots; ++slot) {
        const int *object = state.objects + slot * OBJECT_WORDS;
        if ((object[F_ZONE] >= 0 && object[F_ZONE] != Z_BATTLEFIELD) ||
            (object[F_CONTROLLER] >= 0 && object[F_CONTROLLER] != player)) {
            continue;
        }
        const int *stats = state.stats + slot * STAT_WORDS;
        bool current = stats[STAT_INCARNATION] == object[F_INCARNATION];
        int types = current ? stats[STAT_TYPES] : -1;
        int legendary = current ? stats[STAT_LEGENDARY] : -1;
        if ((types >= 0 && !(types & TYPE_CREATURE)) || legendary == 0) {
            continue;
        }
        if (object[F_ZONE] == Z_BATTLEFIELD && object[F_CONTROLLER] == player && types >= 0 &&
            legendary == 1) {
            applies = true;
            return true;
        }
        unknown = true;
    }
    if (unknown) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    return true;
}

// A maximum needs every potentially relevant current creature fact. A known
// value already covering the generic cost suffices: further reduction is immaterial.
__device__ bool greatest_controlled_creature_stat(
    const ActionState &state, int player, int stat, int limit, int &greatest) {
    if (player < 0 || player >= PLAYER_COUNT || (stat != STAT_POWER && stat != STAT_TOUGHNESS)) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    greatest = 0;
    bool unknown = false;
    for (int slot = 1; slot < state.slots; ++slot) {
        const int *object = state.objects + slot * OBJECT_WORDS;
        if ((object[F_ZONE] >= 0 && object[F_ZONE] != Z_BATTLEFIELD) ||
            (object[F_CONTROLLER] >= 0 && object[F_CONTROLLER] != player)) {
            continue;
        }
        const int *stats = state.stats + slot * STAT_WORDS;
        bool current = stats[STAT_INCARNATION] == object[F_INCARNATION];
        int types = current ? stats[STAT_TYPES] : -1;
        if (types >= 0 && !(types & TYPE_CREATURE)) {
            continue;
        }
        if (object[F_ZONE] != Z_BATTLEFIELD || object[F_CONTROLLER] != player || types < 0 ||
            !(stat == STAT_POWER ? current_power_known(stats) : current_toughness_known(stats))) {
            unknown = true;
            continue;
        }
        if (stats[stat] > greatest) {
            greatest = stats[stat];
        }
    }
    if (unknown && greatest < limit) {
        fail(state.header, ERR_UNKNOWN);
        return false;
    }
    return true;
}

// CR 601.2f: immutable base cost + increases - reductions, then lock the
// resulting cost before mana abilities/payment. This slice modifies generic
// mana only; colored and unit-hybrid groups retain their existing requirements.
__device__ bool total_spell_mana_cost(
    const ActionState &state, const int *card, int player, ManaCostView &cost) {
    // The caller supplies the selected printed or alternative base cost.
    bool creature = (card[CARD_TYPES] & TYPE_CREATURE) != 0;
    long long increases = 0, reductions = 0;
    int intrinsic = card[CARD_NONCREATURE_CAST_REDUCTION];
    if (intrinsic) {
        bool applies = false;
        if (!spell_cost_condition(
                state, player, SPELL_COST_CONDITION_NONCREATURE_CAST_THIS_TURN, applies)) {
            return false;
        }
        reductions += applies ? intrinsic : 0;
    }
    int conditional = card[CARD_CONDITIONAL_GENERIC_REDUCTION];
    int condition = card[CARD_GENERIC_REDUCTION_CONDITION];
    bool greatest_stat =
        conditional && (condition == SPELL_COST_CONDITION_GREATEST_CONTROLLED_CREATURE_TOUGHNESS ||
                           condition == SPELL_COST_CONDITION_GREATEST_CONTROLLED_CREATURE_POWER);
    if (conditional && !greatest_stat) {
        bool applies = false;
        if (!spell_cost_condition(state, player, card[CARD_GENERIC_REDUCTION_CONDITION], applies)) {
            return false;
        }
        reductions += applies ? conditional : 0;
    }
    for (int index = 0; index < state.header[H_SUBSCRIPTION_COUNT]; ++index) {
        const int *rule = state.subscriptions + index * SUB_WORDS;
        if (rule[SUB_STATIC_RULE] != STATIC_GENERIC_SPELL_COST || !rule[SUB_ENABLED] ||
            !rule[SUB_ACTIVE] ||
            !live_source(state.objects, rule[SUB_SOURCE], rule[SUB_INCARNATION], state.slots)) {
            continue;
        }
        const int *source = state.objects + rule[SUB_SOURCE] * OBJECT_WORDS;
        if (source[F_DEFINITION] != rule[SUB_DEFINITION] ||
            ability_loss_timestamp(state.source_info->effects, state.objects, state.subscriptions,
                state.header[H_SUBSCRIPTION_COUNT], rule[SUB_SOURCE], state.slots)) {
            continue;
        }
        if (rule[SUB_PREDICATE] == PRED_SPELL_TYPES) {
            int required = rule[SUB_PREDICATE_VALUE];
            if (required != TYPE_PLANESWALKER) {
                fail(state.header, ERR_PROGRAM);
                return false;
            }
            if ((card[CARD_TYPES] & required) != required) {
                continue;
            }
        } else if (rule[SUB_PREDICATE] == PRED_SPELL_COLORLESS_CREATURE_TYPE) {
            int identity = rule[SUB_PREDICATE_VALUE] - CREATURE_TYPE_ID_FIRST;
            if (identity < 0 || identity >= CREATURE_TYPE_ID_COUNT) {
                fail(state.header, ERR_PROGRAM);
                return false;
            }
            if (!(card[CARD_CREATURE_TYPES_0 + identity / CREATURE_TYPE_ID_BITS] &
                    (1 << (identity % CREATURE_TYPE_ID_BITS)))) {
                continue;
            }
            if (card[CARD_COLORS] < 0) {
                fail(state.header, ERR_UNKNOWN);
                return false;
            }
            if (card[CARD_COLORS] != 0) {
                continue;
            }
        } else if (rule[SUB_PREDICATE]) {
            fail(state.header, ERR_PROGRAM);
            return false;
        }
        int filter = rule[SUB_CREATURE];
        if (filter < -1 || filter > 1) {
            fail(state.header, ERR_PROGRAM);
            return false;
        }
        if (filter >= 0 && filter != int(creature)) {
            continue;
        }
        int relation = rule[SUB_RELATION];
        if (relation != REL_ANY && relation != REL_CONTROLLER && relation != REL_OPPONENT) {
            fail(state.header, ERR_PROGRAM);
            return false;
        }
        if (relation != REL_ANY) {
            int controller = source[F_CONTROLLER];
            if (controller < 0 || controller >= PLAYER_COUNT) {
                fail(state.header, ERR_UNKNOWN);
                return false;
            }
            if ((controller == player) != (relation == REL_CONTROLLER)) {
                continue;
            }
        }
        // The rule tag gives this shared value word its signed-cost meaning.
        int delta = rule[SUB_STATIC_VALUE];
        if (delta > 0) {
            increases += delta;
        } else {
            reductions -= (long long)delta;
        }
    }
    if (greatest_stat) {
        int greatest;
        long long remaining = (long long)cost.generic + increases - reductions;
        int limit = remaining <= 0 ? 0 : remaining > 2147483647LL ? 2147483647 : int(remaining);
        int stat = condition == SPELL_COST_CONDITION_GREATEST_CONTROLLED_CREATURE_POWER
                       ? STAT_POWER
                       : STAT_TOUGHNESS;
        if (!greatest_controlled_creature_stat(state, player, stat, limit, greatest)) {
            return false;
        }
        reductions += greatest;
    }
    return finalize_generic_mana_cost(state.header, cost, increases, reductions);
}
