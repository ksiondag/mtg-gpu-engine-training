// Semantic producer identity, populated only by explicit seeds/native mutations.
extern "C" __global__ void policy_mana_known(
    const int *headers, const int *states, const int *controls, int *all_meta, int games) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    const int *header = headers + game * HEADER_WORDS;
    const int *control = controls + game * MC_WORDS;
    const int *state = states + game * CP_WORDS;
    int *meta = all_meta + game * PM_WORDS;
    if (meta[PM_ERROR] || (header[H_MODE] != M_PRIORITY && header[H_MODE] != M_ANNOUNCEMENT)) {
        return;
    }
    if (header[H_MODE] == M_ANNOUNCEMENT &&
        (!state[CP_EXPECTED_FRAME] || state[CP_SELECTED_REQUEST] < 0)) {
        policy_fault(meta, 9002);
    } else if (!control[MC_KNOWN] || control[MC_ERROR]) {
        policy_fault(meta, 9008);
    }
}

__device__ void policy_mana_data_error(int *control, int error) {
    if (!control[MC_ERROR]) {
        control[MC_ERROR] = error;
    }
    control[MC_KNOWN] = 0;
}

__device__ bool policy_mana_bump(int *control) {
    if (control[MC_LEDGER_GENERATION] == 2147483647) {
        policy_mana_data_error(control, MANA_ERROR_CAPACITY);
        return false;
    }
    ++control[MC_LEDGER_GENERATION];
    return true;
}

__device__ int policy_mana_lot(const int *lots, int actor, int color, int restriction) {
    if (!restriction) {
        return -1;
    }
    for (int lot = 0; lot < RESTRICTED_MANA_LOTS; ++lot) {
        const int *row = lots + lot * RESTRICTED_LOT_WORDS;
        if (row[RML_AMOUNT] > 0 && row[RML_PLAYER] == actor && row[RML_COLOR] == color &&
            row[RML_RESTRICTION] == restriction) {
            return lot;
        }
    }
    return -2;
}

__device__ bool policy_mana_chunk(
    int *control, int *chunks, const int *record, bool merge, int original_ability, int role) {
    int selected = -1;
    if (merge) {
        for (int index = 0; index < POLICY_MANA_CHUNKS; ++index) {
            const int *chunk = chunks + index * MK_WORDS;
            if (chunk[MK_ACTIVE] && chunk[MK_OWNER] == record[MO_PLAYER] &&
                chunk[MK_SOURCE] == record[MO_SOURCE] &&
                chunk[MK_INCARNATION] == record[MO_INCARNATION] &&
                chunk[MK_NATIVE_ABILITY] == record[MO_ABILITY] &&
                chunk[MK_COLOR] == record[MO_COLOR] &&
                chunk[MK_RESTRICTION] == record[MO_RESTRICTION]) {
                selected = index;
                break;
            }
        }
    }
    if (selected >= 0) {
        int *chunk = chunks + selected * MK_WORDS;
        if (chunk[MK_AMOUNT] > 2147483647 - record[MO_AMOUNT]) {
            policy_mana_data_error(control, MANA_ERROR_CAPACITY);
            return false;
        }
        chunk[MK_AMOUNT] += record[MO_AMOUNT];
        return policy_mana_bump(control);
    }
    for (int index = 0; index < POLICY_MANA_CHUNKS; ++index) {
        if (!chunks[index * MK_WORDS + MK_ACTIVE]) {
            selected = index;
            break;
        }
    }
    if (selected < 0 || control[MC_NEXT_ORDER] == 2147483647) {
        policy_mana_data_error(control, MANA_ERROR_CAPACITY);
        return false;
    }
    int *chunk = chunks + selected * MK_WORDS;
    if (chunk[MK_GENERATION] == 2147483647) {
        policy_mana_data_error(control, MANA_ERROR_CAPACITY);
        return false;
    }
    int generation = chunk[MK_GENERATION] + 1;
    for (int word = 0; word < MK_WORDS; ++word) {
        chunk[word] = 0;
    }
    chunk[MK_ACTIVE] = 1;
    chunk[MK_GENERATION] = generation;
    chunk[MK_OWNER] = record[MO_PLAYER];
    chunk[MK_SOURCE] = record[MO_SOURCE];
    chunk[MK_INCARNATION] = record[MO_INCARNATION];
    chunk[MK_DEFINITION] = record[MO_DEFINITION];
    chunk[MK_NATIVE_ABILITY] = record[MO_ABILITY];
    chunk[MK_ORIGINAL_ABILITY] = original_ability;
    chunk[MK_COLOR] = record[MO_COLOR];
    chunk[MK_RESTRICTION] = record[MO_RESTRICTION];
    chunk[MK_AMOUNT] = record[MO_AMOUNT];
    chunk[MK_ORDER] = ++control[MC_NEXT_ORDER];
    chunk[MK_ROLE] = role;
    chunk[MK_PHYSICAL_KIND] = record[MO_PHYSICAL_KIND];
    chunk[MK_PRINTED_DEFINITION] = record[MO_PRINTED_DEFINITION];
    return policy_mana_bump(control);
}

extern "C" __global__ void policy_mana_initialize(const int *headers, const int *mana,
    const int *lots, const int *untracked, const int *seed_chunks, int *all_control,
    int *all_chunks, int games, int seeded) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    int *control = all_control + game * MC_WORDS;
    if (control[MC_KNOWN] || control[MC_ERROR]) {
        return;
    }
    const int *header = headers + game * HEADER_WORDS;
    int *chunks = all_chunks + game * POLICY_MANA_CHUNKS * MK_WORDS;
    long long totals[PLAYER_COUNT * MANA_TYPE_COUNT] = {};
    long long tagged[PLAYER_COUNT * MANA_TYPE_COUNT * 4] = {};
    bool known = true;
    if (seeded) {
        for (int index = 0; index < POLICY_MANA_CHUNKS; ++index) {
            const int *source = seed_chunks + (game * POLICY_MANA_CHUNKS + index) * MK_WORDS;
            for (int word = 0; word < MK_WORDS; ++word) {
                chunks[index * MK_WORDS + word] = source[word];
            }
            if (!source[MK_ACTIVE]) {
                continue;
            }
            int actor = source[MK_OWNER], color = source[MK_COLOR],
                restriction = source[MK_RESTRICTION];
            if (source[MK_ACTIVE] != 1 || source[MK_GENERATION] <= 0 || actor < 0 || actor >= 2 ||
                color < 0 || color >= 6 || restriction < 0 || restriction > 3 ||
                source[MK_AMOUNT] <= 0 || source[MK_RESERVED] || source[MK_SOURCE] <= 0 ||
                source[MK_INCARNATION] <= 0 || source[MK_ORDER] <= 0 ||
                source[MK_PHYSICAL_KIND] < MPK_UNKNOWN || source[MK_PHYSICAL_KIND] > MPK_COPY ||
                (source[MK_PHYSICAL_KIND] == MPK_REAL_CARD && source[MK_PRINTED_DEFINITION] <= 0)) {
                known = false;
                continue;
            }
            int key = actor * 6 + color;
            totals[key] += source[MK_AMOUNT];
            if (restriction) {
                tagged[key * 4 + restriction] += source[MK_AMOUNT];
            }
            control[MC_NEXT_ORDER] = max(control[MC_NEXT_ORDER], source[MK_ORDER]);
        }
    }
    for (int key = 0; key < PLAYER_COUNT * MANA_TYPE_COUNT; ++key) {
        int ordinary = seeded ? untracked[game * PLAYER_COUNT * MANA_TYPE_COUNT + key] : 0;
        known &= ordinary >= 0 && totals[key] + ordinary == mana[game * MANA_WORDS + key];
    }
    for (int lot = 0; lot < RESTRICTED_MANA_LOTS; ++lot) {
        const int *row = lots + (game * RESTRICTED_MANA_LOTS + lot) * RESTRICTED_LOT_WORDS;
        if (!row[RML_AMOUNT]) {
            continue;
        }
        int actor = row[RML_PLAYER], color = row[RML_COLOR], restriction = row[RML_RESTRICTION];
        if (actor < 0 || actor >= 2 || color < 0 || color >= 6 || restriction <= 0 ||
            restriction > 3) {
            known = false;
            continue;
        }
        int key = (actor * 6 + color) * 4 + restriction;
        known &= tagged[key] == row[RML_AMOUNT];
        tagged[key] = 0;
    }
    for (int key = 0; key < PLAYER_COUNT * MANA_TYPE_COUNT * 4; ++key) {
        known &= tagged[key] == 0;
    }
    control[MC_LAST_TURN] = header[H_TURN];
    control[MC_LAST_STEP] = header[H_TURN_STEP];
    control[MC_KNOWN] = known;
    control[MC_LEDGER_GENERATION] = 1;
    if (!known) {
        policy_mana_data_error(control, MANA_ERROR_UNKNOWN);
    }
}

extern "C" __global__ void policy_mana_observer_reset(
    int *arena, const int *controls, int games, int capacity) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    int *row = arena + game * (3 + capacity * MANA_OBSERVATION_WORDS);
    row[0] = row[1] = 0;
    row[2] = controls[game * MC_WORDS + MC_LEDGER_GENERATION];
}

__device__ void policy_mana_expired(int *control, int *chunks, int *reservations) {
    for (int index = 0; index < POLICY_MANA_CHUNKS; ++index) {
        chunks[index * MK_WORDS + MK_ACTIVE] = 0;
        chunks[index * MK_WORDS + MK_AMOUNT] = 0;
        chunks[index * MK_WORDS + MK_RESERVED] = 0;
    }
    for (int word = 0; word < POLICY_COST_UNITS * MR_WORDS; ++word) {
        reservations[word] = 0;
    }
    control[MC_FRAME] = control[MC_PENDING_KIND] = control[MC_ERROR] = 0;
    control[MC_KNOWN] = 1;
    policy_mana_bump(control);
}

extern "C" __global__ void policy_mana_observe(const int *headers, const int *lots,
    const int *arena, int *all_control, int *all_chunks, int *all_reservations, int *all_cast,
    const bool *active, int games, int capacity) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games || !active[game]) {
        return;
    }
    const int *header = headers + game * HEADER_WORDS;
    const int *observations = arena + game * (3 + capacity * MANA_OBSERVATION_WORDS);
    int *control = all_control + game * MC_WORDS;
    int *chunks = all_chunks + game * POLICY_MANA_CHUNKS * MK_WORDS;
    int *reservations = all_reservations + game * POLICY_COST_UNITS * MR_WORDS;
    int *state = all_cast + game * CP_WORDS;
    if (observations[1] || observations[0] < 0 || observations[0] > capacity ||
        observations[2] != control[MC_LEDGER_GENERATION]) {
        policy_mana_data_error(control, MANA_ERROR_EVENT);
        return;
    }
    int base_events = 0, bonus = 0;
    int spent[6 * 4] = {};
    bool owned_spend = false;
    for (int index = 0; index < observations[0]; ++index) {
        const int *record = observations + 3 + index * MANA_OBSERVATION_WORDS;
        if (record[MO_KIND] == MO_KIND_EXPIRE) {
            policy_mana_expired(control, chunks, reservations);
            continue;
        }
        int actor = record[MO_PLAYER], color = record[MO_COLOR],
            restriction = record[MO_RESTRICTION];
        if (actor < 0 || actor >= 2 || color < 0 || color >= 6 || restriction < 0 ||
            restriction > 3 || record[MO_AMOUNT] <= 0) {
            policy_mana_data_error(control, MANA_ERROR_EVENT);
            continue;
        }
        if (record[MO_KIND] == MO_KIND_ADD) {
            if (record[MO_PHYSICAL_KIND] < MPK_UNKNOWN || record[MO_PHYSICAL_KIND] > MPK_COPY ||
                (record[MO_PHYSICAL_KIND] == MPK_REAL_CARD && record[MO_PRINTED_DEFINITION] <= 0)) {
                policy_mana_data_error(control, MANA_ERROR_EVENT);
                continue;
            }
            if (record[MO_REASON] == MO_REASON_BONUS) {
                if (actor != control[MC_ACTOR] ||
                    record[MO_TRANSACTION] != control[MC_PENDING_FRAME] ||
                    (control[MC_PENDING_KIND] != MANA_KIND_DIRECT &&
                        control[MC_PENDING_KIND] != MANA_KIND_FLOAT)) {
                    policy_mana_data_error(control, MANA_ERROR_EVENT);
                }
                bonus += record[MO_AMOUNT];
                continue; // Original independent red is untracked ordinary mana.
            }
            if (record[MO_REASON] == MO_REASON_EFFECT) {
                policy_mana_chunk(
                    control, chunks, record, true, record[MO_ABILITY], MANA_ROLE_FLOAT);
                continue;
            }
            if (record[MO_REASON] != MO_REASON_BASE || actor != control[MC_ACTOR] ||
                record[MO_SOURCE] != control[MC_PENDING_SLOT] ||
                record[MO_INCARNATION] != control[MC_PENDING_INCARNATION] ||
                record[MO_ABILITY] != control[MC_PENDING_ABILITY] ||
                record[MO_COLOR] != control[MC_PENDING_COLOR] ||
                restriction != control[MC_PENDING_RESTRICTION] ||
                record[MO_TRANSACTION] != control[MC_PENDING_FRAME]) {
                policy_mana_data_error(control, MANA_ERROR_EVENT);
                continue;
            }
            ++base_events;
            if (control[MC_PENDING_KIND] == MANA_KIND_FLOAT) {
                policy_mana_chunk(control, chunks, record, false,
                    control[MC_PENDING_ORIGINAL_ABILITY], control[MC_PENDING_ROLE]);
            } else if (control[MC_PENDING_KIND] == MANA_KIND_DIRECT) {
                int unit = control[MC_PENDING_UNIT];
                int lot =
                    policy_mana_lot(lots + game * RESTRICTED_MANA_WORDS, actor, color, restriction);
                if (unit < 0 || unit >= state[CP_COUNT] || record[MO_AMOUNT] != 1 || lot == -2 ||
                    (state[CP_PAID] & (1u << unit))) {
                    policy_mana_data_error(control, MANA_ERROR_EVENT);
                    continue;
                }
                int *reserved = reservations + unit * MR_WORDS;
                reserved[MR_KIND] = MANA_KIND_DIRECT;
                reserved[MR_COLOR] = color;
                reserved[MR_CHUNK] = -1;
                reserved[MR_LOT] = lot;
                reserved[MR_RESTRICTION] = restriction;
                state[CP_PAID] |= 1u << unit;
                ++state[CP_SPEND0 + color];
                policy_mana_bump(control);
            } else {
                policy_mana_data_error(control, MANA_ERROR_EVENT);
            }
        } else if (record[MO_KIND] == MO_KIND_SPEND) {
            if (control[MC_PENDING_KIND] == MANA_KIND_COMPLETE && actor == control[MC_ACTOR] &&
                record[MO_TRANSACTION] == control[MC_PENDING_FRAME]) {
                int key = color * 4 + restriction;
                if (spent[key] > 2147483647 - record[MO_AMOUNT]) {
                    policy_mana_data_error(control, MANA_ERROR_EVENT);
                } else {
                    spent[key] += record[MO_AMOUNT];
                }
                owned_spend = true;
            } else {
                for (int chunk = 0; chunk < POLICY_MANA_CHUNKS; ++chunk) {
                    const int *item = chunks + chunk * MK_WORDS;
                    if (item[MK_ACTIVE] && item[MK_OWNER] == actor && item[MK_COLOR] == color &&
                        item[MK_RESTRICTION] == restriction) {
                        policy_mana_data_error(control, MANA_ERROR_UNKNOWN);
                    }
                }
            }
        } else {
            policy_mana_data_error(control, MANA_ERROR_EVENT);
        }
    }
    if (owned_spend) {
        for (int unit = 0; unit < state[CP_COUNT]; ++unit) {
            int *reserved = reservations + unit * MR_WORDS;
            if (reserved[MR_KIND] == MANA_KIND_CONVOKE) {
                continue;
            }
            int color = reserved[MR_COLOR], restriction = reserved[MR_RESTRICTION];
            if (!reserved[MR_KIND] || color < 0 || color >= 6 || restriction < 0 ||
                restriction > 3 || --spent[color * 4 + restriction] < 0) {
                policy_mana_data_error(control, MANA_ERROR_EVENT);
                continue;
            }
            if (reserved[MR_KIND] == MANA_KIND_TRACKED) {
                int chunk = reserved[MR_CHUNK];
                if (chunk < 0 || chunk >= POLICY_MANA_CHUNKS) {
                    policy_mana_data_error(control, MANA_ERROR_EVENT);
                    continue;
                }
                int *item = chunks + chunk * MK_WORDS;
                if (!item[MK_ACTIVE] || item[MK_GENERATION] != reserved[MR_CHUNK_GENERATION] ||
                    item[MK_AMOUNT] <= 0 || item[MK_RESERVED] <= 0) {
                    policy_mana_data_error(control, MANA_ERROR_EVENT);
                    continue;
                }
                --item[MK_AMOUNT];
                --item[MK_RESERVED];
                item[MK_ACTIVE] = item[MK_AMOUNT] > 0;
            }
        }
        for (int key = 0; key < 24; ++key) {
            if (spent[key]) {
                policy_mana_data_error(control, MANA_ERROR_EVENT);
            }
        }
        if (header[H_ANNOUNCEMENT_FRAME] == control[MC_PENDING_FRAME]) {
            policy_mana_data_error(control, MANA_ERROR_EVENT);
        }
        for (int word = 0; word < POLICY_COST_UNITS * MR_WORDS; ++word) {
            reservations[word] = 0;
        }
        control[MC_FRAME] = control[MC_PENDING_KIND] = 0;
        policy_mana_bump(control);
    } else if (control[MC_PENDING_KIND] == MANA_KIND_DIRECT ||
               control[MC_PENDING_KIND] == MANA_KIND_FLOAT) {
        if (base_events != (control[MC_PENDING_AMOUNT] > 0) || bonus != control[MC_PENDING_BONUS]) {
            policy_mana_data_error(control, MANA_ERROR_EVENT);
        }
        control[MC_PENDING_KIND] = 0;
    } else if (control[MC_PENDING_KIND] == MANA_KIND_COMPLETE &&
               header[H_ANNOUNCEMENT_FRAME] != control[MC_PENDING_FRAME]) {
        // Zero-mana and all-convoke costs have no SPEND occurrence.
        for (int unit = 0; unit < state[CP_COUNT]; ++unit) {
            if (reservations[unit * MR_WORDS + MR_KIND] != MANA_KIND_CONVOKE) {
                policy_mana_data_error(control, MANA_ERROR_EVENT);
            }
        }
        for (int word = 0; word < POLICY_COST_UNITS * MR_WORDS; ++word) {
            reservations[word] = 0;
        }
        control[MC_FRAME] = control[MC_PENDING_KIND] = 0;
    }
    control[MC_EVENT_STEPS] = header[H_STEPS];
    control[MC_EVENT_COUNT] = control[MC_EVENT_CURSOR] = observations[0];
    control[MC_LAST_TURN] = header[H_TURN];
    control[MC_LAST_STEP] = header[H_TURN_STEP];
}

__device__ int policy_mana_project_source(
    const int *objects, const int *chunks, int source, int slots) {
    if (source >= 0) {
        return source;
    }
    int index = -source - 1;
    if (index < 0 || index >= POLICY_MANA_CHUNKS) {
        return 0;
    }
    const int *chunk = chunks + index * MK_WORDS;
    int producer = chunk[MK_SOURCE];
    if (!chunk[MK_ACTIVE] || producer <= 0 || producer >= slots) {
        return 0;
    }
    const int *object = objects + producer * OBJECT_WORDS;
    bool exact = object[F_INCARNATION] == chunk[MK_INCARNATION];
    bool physical = chunk[MK_PHYSICAL_KIND] == MPK_REAL_CARD && chunk[MK_PRINTED_DEFINITION] > 0 &&
                    object[F_TOKEN] == 0 && object[F_SPELL_COPY] == COPY_KIND_NONE &&
                    object[F_PRINTED_DEFINITION] == chunk[MK_PRINTED_DEFINITION];
    return exact || physical ? producer : 0;
}

__device__ void policy_mana_project_payment(int family, int operand, float *features) {
    features[4] = operand % 8;
    features[5] = family == PF_PAY || family == PF_CONVOKE ? operand / 8 : 0;
    features[10] = family == PF_FLOAT && operand / 8 == 20000000 ? 2 : 0;
}

// Original S pool contains untagged, unreserved quantities. Tagged chunks are
// represented in provenance; native aggregate retains both until actual COMPLETE.
__device__ int policy_mana_project_pool(const int *header, const int *mana, const int *lots,
    const int *control, const int *reservations, int actor, int color) {
    long long amount = mana[actor * MANA_TYPE_COUNT + color];
    for (int index = 0; index < RESTRICTED_MANA_LOTS; ++index) {
        const int *lot = lots + index * RESTRICTED_LOT_WORDS;
        if (lot[RML_AMOUNT] && lot[RML_PLAYER] == actor && lot[RML_COLOR] == color) {
            amount -= lot[RML_AMOUNT];
        }
    }
    if (control[MC_FRAME] && control[MC_FRAME] == header[H_ANNOUNCEMENT_FRAME] &&
        control[MC_ACTOR] == actor) {
        for (int index = 0; index < POLICY_COST_UNITS; ++index) {
            const int *reserved = reservations + index * MR_WORDS;
            if (reserved[MR_KIND] && reserved[MR_KIND] != MANA_KIND_CONVOKE &&
                reserved[MR_COLOR] == color && reserved[MR_RESTRICTION] == MR_NONE) {
                --amount;
            }
        }
    }
    return amount >= 0 && amount <= 2147483647 ? int(amount) : -1;
}
