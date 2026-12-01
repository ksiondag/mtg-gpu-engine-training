// Mana-cost view references immutable card/ability descriptors, never a provider's
// claimed permissions. One unit hybrid group may consume either listed color;
// generic spending can use any mana left after the colored requirements.

__device__ ManaCostView card_mana_cost(const int *card) {
    return {card[CARD_GENERIC], card + CARD_WHITE, card[CARD_HYBRID_MASK], card[CARD_HYBRID_COUNT]};
}

__device__ ManaCostView ability_mana_cost(const int *ability) {
    return {ability[ACTIVATION_GENERIC], ability + ACTIVATION_WHITE,
        ability[ACTIVATION_HYBRID_MASK], ability[ACTIVATION_HYBRID_COUNT]};
}

__device__ bool validate_mana_spending(int *header, const int *request, const int *available,
    const ManaCostView &cost, int &spent_colors) {
    if (cost.generic < 0 || cost.hybrid_count < 0 ||
        (cost.hybrid_mask & ~((1 << MANA_TYPE_COUNT) - 1)) ||
        (cost.hybrid_count > 0 && !cost.hybrid_mask)) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    long long spent = 0, required = (long long)cost.generic + cost.hybrid_count;
    long long hybrid_available = 0;
    spent_colors = 0;
    for (int color = 0; color < MANA_TYPE_COUNT; ++color) {
        int amount = request[ANN_WHITE + color], colored = cost.colored[color];
        if (colored < 0) {
            fail(header, ERR_PROGRAM);
            return false;
        }
        if (amount < 0 || amount < colored || amount > available[color]) {
            fail(header, ERR_COMMAND);
            return false;
        }
        spent += amount;
        required += colored;
        if (cost.hybrid_mask & (1 << color)) {
            hybrid_available += amount - colored;
        }
        spent_colors += amount > 0;
    }
    if (spent != required || hybrid_available < cost.hybrid_count) {
        fail(header, ERR_COMMAND);
        return false;
    }
    return true;
}

// Apply all generic increases before all reductions, with one final zero floor.
// Both spell and activation costs use this step before payment mutates mana.
__device__ bool finalize_generic_mana_cost(
    int *header, ManaCostView &cost, long long increases, long long reductions) {
    if (cost.generic < 0 || increases < 0 || reductions < 0) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    long long generic = (long long)cost.generic + increases - reductions;
    if (generic > 2147483647LL) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    cost.generic = generic > 0 ? int(generic) : 0;
    return true;
}

// CR601.2b: choose each generic-two/colored alternative before cost modifiers.
// The immutable descriptor and request each contain five six-bit WUBRG counts.
// Copy requirements before editing: descriptors may never become mutable state.
__device__ bool select_two_brid_cost(
    int *header, int descriptor, int selected, ManaCostView &cost, int *colored) {
    if (descriptor < 0 || selected < 0 || (descriptor >> 30) || (selected >> 30)) {
        fail(header, ERR_COMMAND);
        return false;
    }
    long long generic = cost.generic;
    for (int color = 0; color < MANA_TYPE_COUNT; ++color) {
        long long required = cost.colored[color];
        if (color < 5) {
            int count = (descriptor >> (6 * color)) & 63;
            int chosen = (selected >> (6 * color)) & 63;
            if (chosen > count) {
                fail(header, ERR_COMMAND);
                return false;
            }
            generic += 2LL * (count - chosen);
            required += chosen;
        }
        if (required < 0 || required > 2147483647LL || generic > 2147483647LL) {
            fail(header, ERR_CAPACITY);
            return false;
        }
        colored[color] = int(required);
    }
    cost.generic = int(generic);
    cost.colored = colored;
    return true;
}
