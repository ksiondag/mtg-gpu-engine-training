// CR608.2h queries and CR611.2c fixed-set modifiers. No card identities here.
__device__ bool effect_count_controller_type(const EffectState &state, int types) {
    const int *frame = state.stack + (state.header[H_STACK_COUNT] - 1) * FRAME_WORDS;
    int controller = frame[FR_CONTROLLER];
    if (controller < 0 || controller >= PLAYER_COUNT || types <= 0) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    int count = 0;
    for (int slot = 1; slot < state.slots; ++slot) {
        const int *object = state.objects + slot * OBJECT_WORDS;
        if ((object[F_ZONE] >= 0 && object[F_ZONE] != Z_BATTLEFIELD) ||
            (object[F_CONTROLLER] >= 0 && object[F_CONTROLLER] != controller)) {
            continue;
        }
        const int *stats = state.stats + slot * STAT_WORDS;
        bool known_type =
            stats[STAT_INCARNATION] == object[F_INCARNATION] && stats[STAT_TYPES] >= 0;
        if (known_type && !(stats[STAT_TYPES] & types)) {
            continue;
        }
        if (object[F_ZONE] != Z_BATTLEFIELD || object[F_CONTROLLER] != controller || !known_type) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
        ++count;
    }
    state.header[H_VALUE] = count;
    return true;
}

// Capture the accumulator once in the existing recipient/lifetime modifier.
// Later changes to the counted set cannot recalculate this CR611.2c effect.
__device__ bool effect_modify_target_value(const EffectState &state, int toughness) {
    return effect_modify_target(state, state.header[H_VALUE], toughness);
}

// A nontargeted source modifier retains the frame's exact battlefield lifetime.
// The accumulator is captured once; changes to controller/set never recalculate it.
__device__ bool effect_modify_source_value(const EffectState &state, int toughness) {
    return effect_modify_source(state, state.header[H_VALUE], toughness);
}

// One reservation/commit fixes the same creature set for both changes, even X=0.
__device__ bool effect_modify_controller_creatures_value(
    const EffectState &state, int toughness, int keywords) {
    if (keywords < 0 || (keywords & ~KEYWORD_MASK)) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    return effect_controller_creatures(state, state.header[H_VALUE], toughness, keywords);
}

// The recipient's old lifetime may be gone; then no subject information is needed.
// Entry occurrences name the pre-movement lifetime, while the entered one is +1.
__device__ bool effect_modify_source_entry_power(const EffectState &state) {
    const int *frame = state.stack + (state.header[H_STACK_COUNT] - 1) * FRAME_WORDS;
    if (!live_source(state.objects, frame[FR_SOURCE], frame[FR_INCARNATION], state.slots)) {
        return true;
    }
    int value = 0;
    if (!read_source_information(*state.actions->source_info, frame[FR_EVENT_SUBJECT],
            frame[FR_EVENT_SUBJECT_INCARNATION] + 1, state.slots,
            SOURCE_PROPERTY_ENTRY_SUBJECT_POWER, value)) {
        return false;
    }
    // CR107.1b: a negative calculated modifier amount uses zero; the signed
    // source fact remains known and is not an UNKNOWN sentinel.
    return effect_modify_source(state, value < 0 ? 0 : value, 0);
}

// Count cards by hand/graveyard zone ownership at resolution. Tokens/copies are not cards.
// The sign is an explicit effect parameter, not a sentinel for unknown information.
__device__ bool effect_count_controller_zone_cards(const EffectState &state, int zone, int sign) {
    int player = effect_frame(state)[FR_CONTROLLER];
    if ((zone != Z_GRAVEYARD && zone != Z_HAND) || (sign != 1 && sign != -1) || player < 0 ||
        player >= PLAYER_COUNT) {
        fail(state.header, ERR_PROGRAM);
        return false;
    }
    int count = 0;
    for (int slot = 1; slot < state.slots; ++slot) {
        const int *object = state.objects + slot * OBJECT_WORDS;
        if (object[F_ZONE] != zone || object[F_TOKEN] == 1 || object[F_SPELL_COPY] > 0 ||
            (object[F_OWNER] >= 0 && object[F_OWNER] < PLAYER_COUNT && object[F_OWNER] != player)) {
            continue;
        }
        if (object[F_OWNER] < 0 || object[F_OWNER] >= PLAYER_COUNT || object[F_TOKEN] != 0 ||
            object[F_SPELL_COPY] < 0) {
            fail(state.header, ERR_UNKNOWN);
            return false;
        }
        ++count;
    }
    state.header[H_VALUE] = sign * count;
    return true;
}

__device__ bool effect_lose_controller_life(const EffectState &state, int amount);

// Private import from the cost-query owner; both consumers use current facts.
__device__ bool greatest_controlled_creature_stat(
    const ActionState &state, int player, int stat, int limit, int &greatest);

__device__ bool effect_read_greatest_controlled_creature_power(const EffectState &state) {
    int greatest;
    if (!greatest_controlled_creature_stat(
            *state.actions, effect_frame(state)[FR_CONTROLLER], STAT_POWER, 2147483647, greatest)) {
        return false;
    }
    state.header[H_VALUE] = greatest;
    return true;
}

__device__ bool effect_lose_controller_drawn_life(const EffectState &state) {
    return effect_lose_controller_life(state, state.header[H_RESOLUTION_DRAWN]);
}
