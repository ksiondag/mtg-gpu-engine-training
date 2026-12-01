// CR 611.3a/b: current recipient membership, without persistent grant copies.
// CR 606: the resolved child remains an ordinary loyalty activation template.
__device__ int granted_loyalty_provider(
    const ActionState &state, const int *ability, int player, int recipient_loss = 0) {
    bool unknown = false;
    for (int index = 0; index < state.header[H_SUBSCRIPTION_COUNT]; ++index) {
        const int *rule = state.subscriptions + index * SUB_WORDS;
        if (rule[SUB_STATIC_RULE] != STATIC_CONTROLLED_PLANESWALKERS_GRANTED_LOYALTY ||
            rule[SUB_ABILITY] != ability[ACTIVATION_GRANTING_ABILITY] ||
            rule[SUB_STATIC_VALUE] != ability[ACTIVATION_ABILITY] ||
            rule[SUB_DEFINITION] != ability[ACTIVATION_DEFINITION] || !rule[SUB_ENABLED]) {
            continue;
        }
        if (recipient_loss && rule[SUB_TIMESTAMP] <= recipient_loss) {
            continue;
        }
        int slot = rule[SUB_SOURCE];
        if (ability_loss_timestamp(state.source_info->effects, state.objects, state.subscriptions,
                state.header[H_SUBSCRIPTION_COUNT], slot, state.slots)) {
            continue;
        }
        if (slot <= 0 || slot >= state.slots) {
            return -2;
        }
        const int *source = state.objects + slot * OBJECT_WORDS;
        if ((source[F_ZONE] >= 0 && source[F_ZONE] != Z_BATTLEFIELD) ||
            (source[F_INCARNATION] >= 0 && rule[SUB_INCARNATION] >= 0 &&
                source[F_INCARNATION] != rule[SUB_INCARNATION]) ||
            (source[F_DEFINITION] >= 0 && source[F_DEFINITION] != rule[SUB_DEFINITION]) ||
            (source[F_CONTROLLER] >= 0 && source[F_CONTROLLER] < PLAYER_COUNT &&
                source[F_CONTROLLER] != player)) {
            continue;
        }
        if (source[F_ZONE] < 0 || source[F_INCARNATION] < 0 || rule[SUB_INCARNATION] < 0 ||
            source[F_DEFINITION] < 0 || source[F_CONTROLLER] < 0 ||
            source[F_CONTROLLER] >= PLAYER_COUNT || rule[SUB_ENABLED] < 0) {
            unknown = true;
            continue;
        }
        return 1;
    }
    return unknown ? -1 : 0;
}

__device__ const int *lookup_activated_ability(
    const ActionState &state, int recipient, int ability_id, int player, int &error) {
    error = 0;
    const int *object = state.objects + recipient * OBJECT_WORDS;
    bool unknown = false;
    int loss = ability_loss_timestamp(state.source_info->effects, state.objects,
        state.subscriptions, state.header[H_SUBSCRIPTION_COUNT], recipient, state.slots);
    for (int index = 0; index < state.activation_count; ++index) {
        const int *ability = state.activations + index * ACTIVATION_WORDS;
        if (ability[ACTIVATION_ABILITY] != ability_id) {
            continue;
        }
        if (!ability[ACTIVATION_GRANTING_ABILITY]) {
            if (!loss && ability[ACTIVATION_DEFINITION] == object[F_DEFINITION]) {
                return ability;
            }
            continue;
        }
        if (object[F_ZONE] != Z_BATTLEFIELD ||
            (object[F_CONTROLLER] >= 0 && object[F_CONTROLLER] != player)) {
            continue;
        }
        bool linked_mana = false;
        if (ability[ACTIVATION_MANA]) {
            for (int row = 0; row < EFFECTS; ++row) {
                const int *grant = state.effects + row * EFFECT_WORDS;
                linked_mana |= grant[FX_ACTIVE] && grant[FX_KIND] == FX_KIND_LINKED_LAND_MANA &&
                               grant[FX_TARGET] == recipient &&
                               grant[FX_INCARNATION] == object[F_INCARNATION] &&
                               grant[FX_KEYWORDS] == ability_id &&
                               (!loss || grant[FX_TIMESTAMP] > loss);
            }
        }
        if (linked_mana) {
            return ability;
        }
        bool attached_grant = false;
        for (int sub = 0; sub < state.header[H_SUBSCRIPTION_COUNT]; ++sub) {
            const int *rule = state.subscriptions + sub * SUB_WORDS;
            if (rule[SUB_STATIC_RULE] != STATIC_ATTACHED_CREATURE_GRANTED_ACTIVATION ||
                rule[SUB_ABILITY] != ability[ACTIVATION_GRANTING_ABILITY] ||
                rule[SUB_STATIC_VALUE] != ability_id || !rule[SUB_ENABLED] ||
                rule[SUB_DEFINITION] != ability[ACTIVATION_DEFINITION] ||
                !live_source(state.objects, rule[SUB_SOURCE], rule[SUB_INCARNATION], state.slots)) {
                continue;
            }
            const int *aura = state.objects + rule[SUB_SOURCE] * OBJECT_WORDS;
            if (aura[F_DEFINITION] == rule[SUB_DEFINITION] && aura[F_ATTACHED] == recipient &&
                aura[F_ATTACHED_INCARNATION] == object[F_INCARNATION] &&
                (!loss || rule[SUB_TIMESTAMP] > loss) &&
                !ability_loss_timestamp(state.source_info->effects, state.objects,
                    state.subscriptions, state.header[H_SUBSCRIPTION_COUNT], rule[SUB_SOURCE],
                    state.slots)) {
                attached_grant = true;
            }
        }
        const int *stats = state.stats + recipient * STAT_WORDS;
        if (attached_grant && stats[STAT_INCARNATION] == object[F_INCARNATION] &&
            stats[STAT_TYPES] >= 0 && (stats[STAT_TYPES] & TYPE_CREATURE)) {
            return ability;
        }
        if (stats[STAT_INCARNATION] == object[F_INCARNATION] && stats[STAT_TYPES] >= 0 &&
            !(stats[STAT_TYPES] & TYPE_PLANESWALKER)) {
            continue;
        }
        int provider = granted_loyalty_provider(state, ability, player, loss);
        if (provider == -2) {
            error = ERR_PROGRAM;
            return nullptr;
        }
        if (!provider) {
            continue;
        }
        if (provider < 0 || object[F_CONTROLLER] < 0 ||
            stats[STAT_INCARNATION] != object[F_INCARNATION] || stats[STAT_TYPES] < 0) {
            unknown = true;
            continue;
        }
        return ability;
    }
    if (unknown) {
        error = ERR_UNKNOWN;
    }
    return nullptr;
}

// Command callers retain their ordinary error transition. Read-only consumers use
// the same lookup directly and preserve unresolved native facts without world writes.
__device__ const int *resolve_activated_ability(
    const ActionState &state, int recipient, int ability_id, int player) {
    int error = 0;
    const int *ability = lookup_activated_ability(state, recipient, ability_id, player, error);
    // A known printed profile can be absent from the current layer-6 result.
    // That is an illegal activation, not missing implementation support. Keep
    // read-only enumeration's absent/no-error contract in lookup unchanged.
    if (!ability && !error &&
        activated_ability(
            state, state.objects[recipient * OBJECT_WORDS + F_DEFINITION], ability_id)) {
        error = ERR_COMMAND;
    }
    if (error) {
        fail(state.header, error);
    }
    return ability;
}
