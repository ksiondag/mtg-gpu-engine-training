// CR 106.6: spending restrictions belong to mana, not the producing object.
// The ordinary pool stores aggregate color totals; these lots are its restricted
// subset. Allocation is a decision input, independent of the rules predicate.

__device__ bool restricted_mana_permits(int restriction, const ManaUseView &use) {
    return restriction == MR_NONE ||
           (restriction == MR_NOT_HAND_SPELL && !(use.spell && use.origin == Z_HAND)) ||
           (restriction == MR_NONCREATURE_SPELL && use.spell && use.types >= 0 &&
               !(use.types & TYPE_CREATURE)) ||
           (restriction == MR_PLANESWALKER_SPELL && use.spell && use.types >= 0 &&
               (use.types & TYPE_PLANESWALKER));
}

__device__ void clear_restricted_mana(int *lots) {
    for (int word = 0; word < RESTRICTED_MANA_WORDS; ++word) {
        lots[word] = 0;
    }
}

__device__ void copy_restricted_mana(const int *source, int *destination) {
    for (int word = 0; word < RESTRICTED_MANA_WORDS; ++word) {
        destination[word] = source[word];
    }
}

__device__ bool add_restricted_mana(
    int *header, int *lots, int player, int color, int restriction, int amount) {
    if (restriction == MR_NONE) {
        return true;
    }
    if ((restriction != MR_NOT_HAND_SPELL && restriction != MR_NONCREATURE_SPELL &&
            restriction != MR_PLANESWALKER_SPELL) ||
        player < 0 || player >= PLAYER_COUNT || color < 0 || color >= MANA_TYPE_COUNT ||
        amount <= 0) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    int empty = -1;
    for (int index = 0; index < RESTRICTED_MANA_LOTS; ++index) {
        int *lot = lots + index * RESTRICTED_LOT_WORDS;
        if (!lot[RML_AMOUNT]) {
            if (empty < 0) {
                empty = index;
            }
            continue;
        }
        if (lot[RML_PLAYER] == player && lot[RML_COLOR] == color &&
            lot[RML_RESTRICTION] == restriction) {
            if (lot[RML_AMOUNT] > 2147483647 - amount) {
                fail(header, ERR_CAPACITY);
                return false;
            }
            lot[RML_AMOUNT] += amount;
            return true;
        }
    }
    if (empty < 0) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    int *lot = lots + empty * RESTRICTED_LOT_WORDS;
    lot[RML_PLAYER] = player;
    lot[RML_COLOR] = color;
    lot[RML_RESTRICTION] = restriction;
    lot[RML_AMOUNT] = amount;
    return true;
}

__device__ bool validate_restricted_spending(int *header, const int *request, int player,
    const int *available, const int *lots, const int *spends, int capacity,
    const ManaUseView &use) {
    int start = request[ANN_RESTRICTED_START], count = request[ANN_RESTRICTED_COUNT];
    if (start < 0 || start > capacity || count < 0 || count > capacity - start) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    int restricted[MANA_TYPE_COUNT] = {}, allocated[MANA_TYPE_COUNT] = {};
    for (int index = 0; index < RESTRICTED_MANA_LOTS; ++index) {
        const int *lot = lots + index * RESTRICTED_LOT_WORDS;
        if (lot[RML_AMOUNT] && lot[RML_PLAYER] == player) {
            restricted[lot[RML_COLOR]] += lot[RML_AMOUNT];
        }
    }
    for (int index = 0; index < count; ++index) {
        const int *allocation = spends + (start + index) * RESTRICTED_SPEND_WORDS;
        int color = allocation[RMS_COLOR], restriction = allocation[RMS_RESTRICTION];
        int amount = allocation[RMS_AMOUNT];
        if (color < 0 || color >= MANA_TYPE_COUNT || amount <= 0 ||
            (restriction != MR_NOT_HAND_SPELL && restriction != MR_NONCREATURE_SPELL &&
                restriction != MR_PLANESWALKER_SPELL) ||
            !restricted_mana_permits(restriction, use)) {
            fail(header, ERR_COMMAND);
            return false;
        }
        for (int previous = 0; previous < index; ++previous) {
            const int *other = spends + (start + previous) * RESTRICTED_SPEND_WORDS;
            if (other[RMS_COLOR] == color && other[RMS_RESTRICTION] == restriction) {
                fail(header, ERR_COMMAND);
                return false;
            }
        }
        bool found = false;
        for (int lot_index = 0; lot_index < RESTRICTED_MANA_LOTS; ++lot_index) {
            const int *lot = lots + lot_index * RESTRICTED_LOT_WORDS;
            if (lot[RML_AMOUNT] && lot[RML_PLAYER] == player && lot[RML_COLOR] == color &&
                lot[RML_RESTRICTION] == restriction && lot[RML_AMOUNT] >= amount) {
                found = true;
                break;
            }
        }
        if (!found || amount > request[ANN_WHITE + color] - allocated[color]) {
            fail(header, ERR_COMMAND);
            return false;
        }
        allocated[color] += amount;
    }
    for (int color = 0; color < MANA_TYPE_COUNT; ++color) {
        int ordinary_spent = request[ANN_WHITE + color] - allocated[color];
        if (ordinary_spent > available[color] - restricted[color]) {
            fail(header, ERR_COMMAND);
            return false;
        }
    }
    return true;
}

// Called only after complete plan, allocation, eligibility and capacity preflight.
__device__ void commit_restricted_spending(
    int *lots, const int *request, int player, const int *spends) {
    for (int index = 0; index < request[ANN_RESTRICTED_COUNT]; ++index) {
        const int *allocation =
            spends + (request[ANN_RESTRICTED_START] + index) * RESTRICTED_SPEND_WORDS;
        for (int lot_index = 0; lot_index < RESTRICTED_MANA_LOTS; ++lot_index) {
            int *lot = lots + lot_index * RESTRICTED_LOT_WORDS;
            if (lot[RML_AMOUNT] && lot[RML_PLAYER] == player &&
                lot[RML_COLOR] == allocation[RMS_COLOR] &&
                lot[RML_RESTRICTION] == allocation[RMS_RESTRICTION]) {
                lot[RML_AMOUNT] -= allocation[RMS_AMOUNT];
                if (!lot[RML_AMOUNT]) {
                    for (int word = 0; word < RESTRICTED_LOT_WORDS; ++word) {
                        lot[word] = 0;
                    }
                }
                break;
            }
        }
    }
}
