// Model input projection only. No gameplay mutation or rules execution.
__device__ int policy_definition(const int *cards, int count, int id) {
    for (int index = 0; index < count; ++index) {
        if (cards[index * CARD_WORDS + CARD_DEFINITION] == id) {
            return index;
        }
    }
    return -1;
}

__device__ bool policy_public_zone(int zone) {
    return zone == Z_BATTLEFIELD || zone == Z_GRAVEYARD || zone == Z_EXILE || zone == Z_STACK ||
           zone == Z_PENDING || zone == Z_COMMAND;
}

__device__ bool policy_token_before(
    int left, int right, const long long *cards, const float *features, const bool *mask) {
    if (mask[left] != mask[right]) {
        return mask[left];
    }
    if (!mask[left]) {
        return left < right;
    }
    for (int key = 0; key < 2; ++key) {
        if (features[left * 16 + key] != features[right * 16 + key]) {
            return features[left * 16 + key] < features[right * 16 + key];
        }
    }
    if (cards[left] != cards[right]) {
        return cards[left] < cards[right];
    }
    for (int key = 2; key < 15; ++key) {
        if (features[left * 16 + key] != features[right * 16 + key]) {
            return features[left * 16 + key] < features[right * 16 + key];
        }
    }
    return left < right;
}

// Physical visibility is exhaustive before any model token is published.
__device__ int policy_visible_count(const bool *mask, int slots) {
    int count = 0;
    for (int slot = 1; slot < slots; ++slot) {
        count += mask[slot];
    }
    return count;
}

__device__ int policy_visible_rank(
    int slot, const long long *cards, const float *features, const bool *mask, int slots) {
    if (!mask[slot]) {
        return 0;
    }
    int count = policy_visible_count(mask, slots);
    if (count > POLICY_MODEL_TOKENS) {
        return -1;
    }
    int rank = 0;
    for (int other = 1; other < slots; ++other) {
        rank += policy_token_before(other, slot, cards, features, mask);
    }
    return rank + 1;
}

__device__ int policy_phase(const int *header) {
    if (header[H_MODE] == M_OPENING) {
        return 0;
    }
    switch (header[H_TURN_STEP]) {
    case STEP_FIRST_MAIN:
        return 0;
    case STEP_SECOND_MAIN:
        return 1;
    case STEP_DECLARE_ATTACKERS:
        return header[H_MODE] == M_TURN_ACTION ? 5 : 2;
    case STEP_DECLARE_BLOCKERS:
        return header[H_MODE] == M_TURN_ACTION ? 6 : 7;
    case STEP_COMBAT_DAMAGE:
        return 3;
    case STEP_BEGIN_COMBAT:
        return 4;
    case STEP_END_COMBAT:
        return 8;
    case STEP_UPKEEP:
        return 9;
    case STEP_END:
        return 10;
    case STEP_CLEANUP:
        return 11;
    case STEP_DRAW:
        return 12;
    case STEP_FIRST_STRIKE_DAMAGE:
        return 13;
    default:
        return 9;
    }
}

extern "C" __global__ void policy_tokens(const int *all_headers, const int *all_objects,
    const int *all_stats, const int *all_combat, const int *all_look_state, const int *all_stack,
    const int *all_turn_objects, const int *definitions, int definition_count, int *all_meta,
    const int *all_records, long long *all_cards, float *all_features, bool *all_mask,
    int *all_indices, int games, int slots) {
    int game = blockIdx.x;
    int slot = threadIdx.x;
    if (game >= games) {
        return;
    }
    const int *objects = all_objects + (long long)game * slots * OBJECT_WORDS;
    const int *stats = all_stats + (long long)game * slots * STAT_WORDS;
    const int *combat = all_combat + (long long)game * slots * COMBAT_WORDS;
    int *meta = all_meta + game * PM_WORDS;
    const int *records = all_records + (long long)game * POLICY_RECORD_WORDS;
    __shared__ long long cards[POLICY_PHYSICAL_SLOTS];
    __shared__ float features[POLICY_PHYSICAL_SLOTS * 16];
    __shared__ bool mask[POLICY_PHYSICAL_SLOTS];
    __shared__ int indices[POLICY_PHYSICAL_SLOTS];
    __shared__ int visible_count;
    if (slot < POLICY_MODEL_TOKENS) {
        all_cards[game * POLICY_MODEL_TOKENS + slot] = 0;
        all_mask[game * POLICY_MODEL_TOKENS + slot] = false;
        for (int key = 0; key < 16; ++key) {
            all_features[(game * POLICY_MODEL_TOKENS + slot) * 16 + key] = 0;
        }
    }
    if (slot < POLICY_PHYSICAL_SLOTS) {
        cards[slot] = 0;
        mask[slot] = false;
        indices[slot] = 0;
        all_indices[game * POLICY_PHYSICAL_SLOTS + slot] = 0;
        for (int key = 0; key < 16; ++key) {
            features[slot * 16 + key] = 0;
        }
        if (slot > 0 && slot < slots) {
            const int *object = objects + slot * OBJECT_WORDS;
            const int *state = stats + slot * STAT_WORDS;
            const int *member = combat + slot * COMBAT_WORDS;
            const int owner = object[F_OWNER], zone = object[F_ZONE];
            const int actor = meta[PM_ACTOR];
            const int *look = all_look_state + game * LOOK_STATE_WORDS;
            const int *header = all_headers + game * HEADER_WORDS;
            bool inspected =
                header[H_MODE] == M_LOOK_CHOICE && look[LS_ACTIVE] &&
                look[LS_KIND] == LOOK_SURVEIL && look[LS_PLAYER] == actor &&
                (header[H_VIEWER] < 0 || header[H_VIEWER] == actor) &&
                meta[PM_MODE] == PMODE_SURVEIL && header[H_STACK_COUNT] &&
                all_stack[(game * QUEUE + header[H_STACK_COUNT] - 1) * FRAME_WORDS + FR_INSTANCE] ==
                    look[LS_INSTANCE] &&
                zone == Z_LIBRARY && owner == actor &&
                ((look[LS_AMOUNT] >= 1 && look[LS_TOP] == slot &&
                     look[LS_INCARNATION] == object[F_INCARNATION]) ||
                    (look[LS_AMOUNT] == 2 && look[LS_SECOND_TOP] == slot &&
                        look[LS_SECOND_INCARNATION] == object[F_INCARNATION]));
            bool searched =
                header[H_MODE] == M_OBJECT_CHOICE &&
                (meta[PM_MODE] == PMODE_BASIC_SEARCH || meta[PM_MODE] == PMODE_LIBRARY_SEARCH ||
                    meta[PM_MODE] == PMODE_GROUPED_SEARCH) &&
                policy_single_search_mode(header[H_PC], header[H_CHOICE_KIND]) == meta[PM_MODE] &&
                meta[PM_STATUS] == 1 && !meta[PM_ERROR] && header[H_CHOICE_PLAYER] == actor &&
                (header[H_VIEWER] < 0 || header[H_VIEWER] == actor) &&
                meta[PM_BOUNDARY_STEPS] == header[H_STEPS] &&
                records[PR_REQUEST] == header[H_CHOICE_REQUEST] && zone == Z_LIBRARY &&
                owner == actor;
            // Revealed-hand choice is public at this native request. Expose
            // the entire revealed owner's hand, including ineligible lands,
            // without publishing another player's unrelated private hand.
            bool revealed_hand = header[H_MODE] == M_OBJECT_CHOICE &&
                                 header[H_CHOICE_KIND] == CHOICE_KIND_REVEALED_HAND_DISCARD &&
                                 meta[PM_MODE] == PMODE_REVEAL_DISCARD && meta[PM_STATUS] == 1 &&
                                 !meta[PM_ERROR] && header[H_CHOICE_PLAYER] == actor &&
                                 meta[PM_BOUNDARY_STEPS] == header[H_STEPS] &&
                                 records[PD_REQUEST] == header[H_CHOICE_REQUEST] &&
                                 records[PD_FRAME] == header[H_CHOICE_FRAME] &&
                                 records[PD_OWNER] == header[H_CHOICE_FILTER] && zone == Z_HAND &&
                                 owner == records[PD_OWNER];
            bool own_outside = header[H_MODE] == M_OBJECT_CHOICE &&
                               meta[PM_MODE] == PMODE_OUTSIDE_PAIR && meta[PM_STATUS] == 1 &&
                               !meta[PM_ERROR] && header[H_CHOICE_PLAYER] == actor &&
                               (header[H_VIEWER] < 0 || header[H_VIEWER] == actor) &&
                               meta[PM_BOUNDARY_STEPS] == header[H_STEPS] &&
                               records[PS_REQUEST] == header[H_CHOICE_REQUEST] &&
                               records[PS_FRAME] == header[H_CHOICE_FRAME] &&
                               (zone == Z_SIDEBOARD || zone == Z_OUTSIDE) && owner == actor;
            // Native reveal, rather than positive simulator definitions, makes
            // these physical names public. Unselected outside cards stay private.
            bool outside_revealed =
                (zone == Z_SIDEBOARD || zone == Z_OUTSIDE || zone == Z_HAND) &&
                object[F_INCARNATION] > 0 &&
                all_turn_objects[((long long)game * slots + slot) * TURN_OBJECT_WORDS +
                                 TO_CARD_PUBLIC_LIFETIME] == object[F_INCARNATION];
            const bool visible =
                object[F_DEFINITION] > 0 &&
                (policy_public_zone(zone) || (zone == Z_HAND && owner == actor) || inspected ||
                    searched || revealed_hand || own_outside || outside_revealed);
            if (visible) {
                int found = policy_definition(definitions, definition_count, object[F_DEFINITION]);
                const int *card = found < 0 ? nullptr : definitions + found * CARD_WORDS;
                bool live_stats =
                    state[STAT_KNOWN] && state[STAT_INCARNATION] == object[F_INCARNATION];
                int types = card ? card[CARD_TYPES] : 0;
                cards[slot] = object[F_DEFINITION];
                mask[slot] = true;
                float *f = features + slot * 16;
                f[0] = owner != actor;
                f[1] = zone;
                f[2] = object[F_TAPPED];
                f[3] = object[F_DAMAGE];
                f[4] = live_stats ? state[STAT_POWER] : (card ? card[CARD_POWER] : 0);
                f[5] = live_stats ? state[STAT_TOUGHNESS] : (card ? card[CARD_TOUGHNESS] : 0);
                f[6] = object[F_LOYALTY];
                f[7] = object[F_COUNTERS];
                f[8] = object[F_MINUS_COUNTERS];
                f[9] = zone == Z_BATTLEFIELD && object[F_CREATURE] &&
                       member[CB_CONTROLLED_SINCE_START] != 1;
                f[10] = ((live_stats ? state[STAT_TYPES] : types) & TYPE_LAND) != 0;
                f[11] = object[F_CREATURE];
                f[12] = (types & TYPE_PLANESWALKER) != 0;
                f[13] = policy_public_zone(zone) || revealed_hand || outside_revealed;
                f[14] = 1;
            }
        }
    }
    __syncthreads();
    if (slot == 0) {
        visible_count = policy_visible_count(mask, slots);
        if (visible_count > POLICY_MODEL_TOKENS && !meta[PM_ERROR]) {
            policy_fault(meta, 9008);
        }
    }
    __syncthreads();
    if (visible_count > POLICY_MODEL_TOKENS) {
        return;
    }
    if (slot < POLICY_PHYSICAL_SLOTS && mask[slot]) {
        int rank = policy_visible_rank(slot, cards, features, mask, slots) - 1;
        indices[slot] = rank + 1;
        all_indices[game * POLICY_PHYSICAL_SLOTS + slot] = indices[slot];
        all_cards[game * POLICY_MODEL_TOKENS + rank] = cards[slot];
        all_mask[game * POLICY_MODEL_TOKENS + rank] = true;
        for (int key = 0; key < 16; ++key) {
            all_features[(game * POLICY_MODEL_TOKENS + rank) * 16 + key] =
                features[slot * 16 + key];
        }
    }
    __syncthreads();
    if (slot > 0 && slot < slots && slot < POLICY_PHYSICAL_SLOTS && indices[slot]) {
        const int *object = objects + slot * OBJECT_WORDS;
        const int *member = combat + slot * COMBAT_WORDS;
        float *f = all_features + (game * POLICY_MODEL_TOKENS + indices[slot] - 1) * 16;
        f[14] = f[15] = 0;
        const int *header = all_headers + game * HEADER_WORDS;
        if (header[H_MODE] == M_OBJECT_CHOICE && meta[PM_STATUS] == 1 && !meta[PM_ERROR] &&
            policy_group_search_kind(header[H_CHOICE_KIND]) &&
            policy_single_search_mode(header[H_PC], header[H_CHOICE_KIND]) == meta[PM_MODE] &&
            records[PR_REQUEST] == header[H_CHOICE_REQUEST] &&
            meta[PM_BOUNDARY_STEPS] == header[H_STEPS] &&
            header[H_CHOICE_PLAYER] == meta[PM_ACTOR] &&
            (header[H_VIEWER] < 0 || header[H_VIEWER] == meta[PM_ACTOR]) &&
            object[F_ZONE] == Z_LIBRARY && object[F_OWNER] == meta[PM_ACTOR] &&
            records[PR_WORDS + FRAME_WORDS + slot] == -object[F_INCARNATION]) {
            // Native selections stay in the library until atomic completion.
            // Hexhaven retains this flag; Fblthp uses the same selection vocabulary.
            f[15] = 1;
        }
        if (header[H_MODE] == M_OBJECT_CHOICE && meta[PM_STATUS] == 1 && !meta[PM_ERROR] &&
            meta[PM_MODE] == PMODE_NAMED_GRAVEYARD_COST &&
            policy_named_cost_kind(header[H_CHOICE_KIND]) &&
            records[PR_REQUEST] == header[H_CHOICE_REQUEST] &&
            meta[PM_BOUNDARY_STEPS] == header[H_STEPS] && object[F_ZONE] == Z_GRAVEYARD &&
            object[F_OWNER] == meta[PM_ACTOR] &&
            records[PR_WORDS + FRAME_WORDS + slot] == -object[F_INCARNATION]) {
            // The native cost has staged this graveyard lifetime, without moving it.
            f[15] = 1;
        }
        if (object[F_ZONE] == Z_HAND && meta[PM_MODE] == PMODE_DISCARD) {
            for (int index = 0; index < meta[PM_CURSOR]; ++index) {
                const int *record = records + index * 4;
                if (record[0] == slot && record[1] == object[F_INCARNATION]) {
                    f[15] = 1;
                }
            }
        }
        if (meta[PM_KIND] == POLICY_DAMAGE_KIND) {
            int assigned = 0;
            bool selected = false;
            for (int index = 0; index < records[DP_CURSOR]; ++index) {
                int packet = records[DP_PACKET_0 + index];
                if (records[DP_ENVELOPE_0 + packet * DP_PACKET_WORDS + DP_PACKET_RECIPIENT] ==
                    slot) {
                    assigned += records[DP_AMOUNT_0 + index];
                    selected = true;
                }
            }
            if (selected) {
                f[15] = 1 + assigned;
            }
        }
        if (object[F_ZONE] == Z_BATTLEFIELD) {
            bool attacking =
                member[CB_ATTACKING] && member[CB_INCARNATION] == object[F_INCARNATION];
            bool blocking = member[CB_BLOCKING] > 0 && meta[PM_MODE] != 6 &&
                            member[CB_INCARNATION] == object[F_INCARNATION];
            int roles =
                int(attacking) + 2 * int(blocking) + 4 * int(attacking && member[CB_BLOCKED]);
            f[13] = 1 + 2 * roles;
            int at = attacking ? member[CB_DEFENDER] : member[CB_BLOCKING];
            if (attacking && member[CB_DEFENDER_KIND] == DEFENDER_PLAYER) {
                f[14] = 1;
            } else if ((attacking || blocking) && at > 0 && at < slots && indices[at] &&
                       objects[at * OBJECT_WORDS + F_INCARNATION] ==
                           (attacking ? member[CB_DEFENDER_INCARNATION]
                                      : member[CB_BLOCKING_INCARNATION])) {
                f[14] = 1 + indices[at];
            }
            if (meta[PM_KIND] == 1 || meta[PM_KIND] == 2) {
                for (int index = 0; index < meta[PM_CURSOR]; ++index) {
                    const int *record = records + index * 4;
                    if (record[0] == slot) {
                        f[15] = record[2] < 0 ? 1 : record[2] == 0 ? 2 : 2 + indices[record[2]];
                        break;
                    }
                }
            }
        }
        if (meta[PM_KIND] == POLICY_PAYMENT_KIND && meta[PM_MODE] == PMODE_WARD_SACRIFICE) {
            for (int index = 0; index < records[RP_PAID]; ++index) {
                const int *selected = records + RP_SOURCES + index * PAYMENT_SOURCE_WORDS;
                if (selected[PAY_SLOT] == slot &&
                    selected[PAY_INCARNATION] == object[F_INCARNATION]) {
                    f[15] = 1;
                }
            }
        }
    }
}

// Retained ability-target facts use current public stack identity, not a card slot.
__device__ void policy_project_stack_target(const int *header, const int *objects, const int *stack,
    const int *indices, int mode, int family, int source, int actor, int slots, float *features) {
    if (mode != PMODE_CAST_TARGET || family != PF_TARGET || source > -4) {
        return;
    }
    int instance = -3 - source;
    for (int index = 0; index < header[H_STACK_COUNT]; ++index) {
        const int *frame = stack + index * FRAME_WORDS;
        if (!frame[FR_VALID] || frame[FR_INSTANCE] != instance || frame[FR_SPELL]) {
            continue;
        }
        features[2] = 0;
        features[6] = index + 1;
        features[8] = frame[FR_CONTROLLER] != actor;
        features[9] = 3;
        // The model vocabulary uses kind4 for nonspell stack items. This is
        // not the native triggered/activated discriminator or a private ability ID.
        features[10] = 4;
        int origin = frame[FR_SOURCE];
        features[11] =
            origin > 0 && origin < slots &&
                    objects[origin * OBJECT_WORDS + F_INCARNATION] == frame[FR_INCARNATION]
                ? indices[origin]
                : 0;
        return;
    }
}

extern "C" __global__ void policy_candidates(const int *all_headers, const int *all_objects,
    const int *all_mana, const int *all_pending, const int *all_stack, const int *activations,
    int activation_count, const int *all_records, const int *all_meta, const int *all_offers,
    const PolicyDamageInfo *all_damage_info, const int *all_indices, const float *formats,
    const long long *episodes, long long *cards, float *features, bool *mask, long long *families,
    long long *sources, int *handles, float *context, long long *seats, long long *status,
    long long *errors, long long *steps, long long *episode_out, float *rewards,
    long long *kind_out, long long *decision_ids, long long *semantic_out,
    long long *components_out, long long *draw_counts, const int *all_mana_chunks,
    const int *all_mana_control, const int *all_mana_reservations, const int *all_restricted_mana,
    int games, int slots) {
    int game = blockIdx.x, item = threadIdx.x;
    if (game >= games) {
        return;
    }
    const int *header = all_headers + game * HEADER_WORDS;
    const int *objects = all_objects + (long long)game * slots * OBJECT_WORDS;
    const int *meta = all_meta + game * PM_WORDS;
    const int *offers = all_offers + game * POLICY_OFFERS * 3;
    const int *records = all_records + game * POLICY_RECORD_WORDS;
    const int *indices = all_indices + game * POLICY_PHYSICAL_SLOTS;
    int actor = meta[PM_ACTOR];
    __shared__ float q[POLICY_OFFERS * 16];
    __shared__ long long ids[POLICY_OFFERS];
    __shared__ bool valid[POLICY_OFFERS];
    const int *offer = offers + item * 3;
    int family = offer[0], source = offer[1], target = offer[2];
    bool has_source = family == PF_LAND || family == PF_CAST || family == PF_ACTIVATE ||
                      family == PF_SKIP || family == PF_ASSIGN || family == PF_PAY ||
                      family == PF_FLOAT || family == PF_CONVOKE || family == PF_DISCARD ||
                      family == PF_DAMAGE || family == PF_TOP || family == PF_GRAVE ||
                      family == PF_COLOR || family == PF_SELECT || family == PF_BEHOLD;
    bool target_choice = family == PF_TARGET || family == PF_DECLINE;
    int source_slot = has_source ? source : 0;
    if (family == PF_PAY && source < 0) {
        source_slot = policy_mana_project_source(
            objects, all_mana_chunks + game * POLICY_MANA_CHUNKS * MK_WORDS, source, slots);
    }
    if (target_choice || family == PF_MODE || family == PF_CONFIRM || family == PF_PAY_EXTRA ||
        (meta[PM_MODE] == PMODE_PLAYER_MAY_WHEEL && family == PF_SELECT) ||
        (meta[PM_MODE] == PMODE_OUTSIDE_PAIR && records[PS_KIND] == CHOICE_KIND_OUTSIDE_MAY) ||
        ((meta[PM_MODE] == PMODE_LOYALTY_X || meta[PM_MODE] == PMODE_CAST_X ||
             meta[PM_MODE] == PMODE_SPELL_COST || meta[PM_MODE] == PMODE_HYBRID_CHOOSE) &&
            family == PF_SELECT)) {
        source_slot = meta[PM_CURSOR];
    }
    if (family == PF_ORDER && source >= 0 && source < QUEUE) {
        source_slot = all_pending[(game * QUEUE + source) * FRAME_WORDS + FR_SOURCE];
    }
    if (meta[PM_MODE] == PMODE_LIFE_PAYMENT || meta[PM_MODE] == PMODE_REMOVE_COUNTERS) {
        source_slot = records[PS_WORDS + FR_SOURCE];
    }
    if (meta[PM_MODE] == PMODE_CHOOSE_TYPE) {
        source_slot = records[PTR_FRAME + FR_SOURCE];
    }
    if (meta[PM_MODE] == PMODE_COPY_TARGET) {
        // Mode 53 projects the resolving parent trigger, even
        // when its source has departed. Native transport cursor names the copy.
        source_slot = records[PR_WORDS + FR_SOURCE];
    }
    if (meta[PM_KIND] == POLICY_PAYMENT_KIND && (family == PF_DECLINE || family == PF_CONFIRM)) {
        source_slot = records[RP_FRAME + FR_SOURCE];
    }
    int source_index = source_slot > 0 && source_slot < slots ? indices[source_slot] : 0;
    const PolicyDamageInfo &damage = all_damage_info[game];
    int damage_target = family == PF_DAMAGE && damage.second > 0 ? damage.second : 0;
    int target_slot = family == PF_DAMAGE ? damage_target : family == PF_TARGET ? source : target;
    bool has_target = family == PF_ASSIGN || family == PF_BOTTOM || family == PF_TARGET ||
                      family == PF_DAMAGE || family == PF_BEHOLD;
    if (meta[PM_MODE] == PMODE_LIBRARY_PLACE) {
        // Native answer1 is BOTTOM, never a physical target slot.
        has_target = false;
    }
    int target_index =
        has_target && target_slot > 0 && target_slot < slots ? indices[target_slot] : 0;
    ids[item] = source_index ? objects[source_slot * OBJECT_WORDS + F_DEFINITION] : 0;
    valid[item] = item < meta[PM_OFFER_COUNT] && meta[PM_STATUS] == 1;
    for (int key = 0; key < 16; ++key) {
        q[item * 16 + key] = 0;
        features[(game * POLICY_OFFERS + item) * 16 + key] = 0;
    }
    float *f = q + item * 16;
    f[0] = family;
    f[1] = source_index;
    f[2] = target_index;
    f[3] = meta[PM_MODE];
    if (family == PF_PAY || family == PF_FLOAT || family == PF_CONVOKE) {
        policy_mana_project_payment(family, target, f);
    }
    if (family == PF_COLOR) {
        // Native WUBRG 0..4; model COLOR operands are 1..5.
        f[4] = target + 1;
    }
    f[6] = family == PF_START ? target : family == PF_CAST ? int(target != 0) : 0;
    if (meta[PM_MODE] == PMODE_OR_COST_CHOOSE && family == PF_CONFIRM) {
        f[6] = target;
    }
    if (family == PF_MODE) {
        // The retained Sublime producer offers negative masks, which have no
        // printed child-ordinal match. Native handles still bind exact children.
        f[6] = ids[item] == 106570 ? 0 : target;
    }
    if (meta[PM_MODE] == PMODE_CHOOSE_SUBJECT_KEYWORD && family == PF_SELECT) {
        // Retained SELECT's raw source is the chosen bit, never a card slot.
        // Its source-card role remains the native choice subject.
        f[6] = policy_scalar_keyword_operand(target);
    }
    if (meta[PM_MODE] == PMODE_CHOOSE_TYPE && family == PF_SELECT) {
        int index = source - CREATURE_TYPE_ID_FIRST;
        f[6] =
            index >= 0 && index < CREATURE_TYPE_ID_COUNT ? policy_creature_type_operands[index] : 0;
    }
    if (meta[PM_MODE] == PMODE_CHOOSE_TYPE && family == PF_MODE) {
        f[12] = target * POLICY_OFFERS;
        f[13] = min(POLICY_OFFERS, records[PT_COUNT] - target * POLICY_OFFERS);
        f[14] = records[PT_COUNT];
        f[15] = 2;
    }
    if (meta[PM_MODE] == PMODE_EFFECT_DISCARD && records[PD_KIND] == CHOICE_KIND_GROUPED_DISCARD &&
        records[PD_WORDS + FR_ABILITY] == 208353) {
        // Retained Garruk context, certified by the shared native group query.
        f[12] = records[PD_REMAINING];
        f[13] = records[PD_PRIOR_COUNT];
        f[14] = records[PD_PRIOR_NONLAND];
    }
    if (meta[PM_MODE] == PMODE_REMOVE_COUNTERS) {
        f[5] = target;
        f[6] = source;
    }
    if (meta[PM_MODE] == PMODE_LIFE_PAYMENT && family == PF_SELECT) {
        f[5] = target;
    }
    if (meta[PM_MODE] == PMODE_MANA_COLOR) {
        const int *domain = records + PS_WORDS + FRAME_WORDS + OBJECT_WORDS;
        f[12] = domain[SQ_AMOUNT];
        f[13] = domain[SQ_RESTRICTION];
        f[14] = domain[SQ_RED_BONUS];
        f[15] = POLICY_SCALAR_VERSION;
    }
    if (meta[PM_MODE] == PMODE_RETURN_GRAVE_AURA && family == PF_SELECT) {
        // Original84 carries Aura in q2 but leaves target role q8/q9 zero.
        int aura = records[PR_DEFINITION], parent = records[PR_WORDS + FR_SOURCE];
        f[2] = aura > 0 && aura < slots ? indices[aura] : 0;
        f[10] = parent > 0 && parent < slots ? indices[parent] : 0;
    }
    if (meta[PM_MODE] == PMODE_LINKED_AURA_RETURN && family == PF_SELECT) {
        int aura = records[EC_SUBJECT], parent = records[EC_WORDS + FR_SOURCE];
        if (!records[EC_STACK_COUNT]) {
            parent = records[EC_DURATION + ZD_SOURCE];
        }
        f[2] = aura > 0 && aura < slots ? indices[aura] : 0;
        f[10] = parent > 0 && parent < slots ? indices[parent] : 0;
    }
    if (meta[PM_MODE] == PMODE_RETURN_LAND_BEHOLD) {
        int parent = records[EC_WORDS + FR_SOURCE];
        f[10] = parent > 0 && parent < slots ? indices[parent] : 0;
        f[12] = 1;
    }
    if (meta[PM_MODE] == PMODE_RESOLUTION_COPY_CAST) {
        f[12] = header[H_CARD_COPY_BUDGET] - 1;
    }
    if (meta[PM_MODE] == PMODE_NAMED_GRAVEYARD_COST) {
        f[12] = records[PR_EXTRA12];
        f[13] = records[PR_EXTRA13];
        f[14] = records[PR_EXTRA13] - records[PR_EXTRA12];
        f[15] = 1; // Marks this projection's encoding.
    }
    if (meta[PM_MODE] == PMODE_PLAYER_MAY_WHEEL) {
        f[5] = 7;
        f[12] = records[PR_EXTRA12];
        f[13] = records[PR_EXTRA13];
    } else if (meta[PM_MODE] == PMODE_OPTIONAL_SEARCH ||
               (meta[PM_MODE] == PMODE_LIBRARY_SEARCH &&
                   policy_group_search_kind(records[PR_KIND]))) {
        f[12] = records[PR_EXTRA12];
    }
    if (family == PF_ACTIVATE && source_slot > 0 && source_slot < slots) {
        // Retained q[6] follows the ORIGINAL ALL-printed profile order.
        // Exact printed ability IDs remain exclusively in the private handle.
        int ordinal = 0;
        for (int index = 0; index < activation_count; ++index) {
            const int *profile = activations + index * ACTIVATION_WORDS;
            if (profile[ACTIVATION_GRANTING_ABILITY] && profile[ACTIVATION_ABILITY] == target) {
                // Granted ability: the actual source remains the recipient;
                // q6 distinguishes grants independently of provider/menu order.
                f[6] = policy_granted_activation_operand(profile[ACTIVATION_DEFINITION], target);
                break;
            }
            if (profile[ACTIVATION_DEFINITION] ==
                objects[source_slot * OBJECT_WORDS + F_DEFINITION]) {
                ++ordinal;
                if (profile[ACTIVATION_ABILITY] == target) {
                    f[6] = policy_retained_activation_ordinal(
                        profile[ACTIVATION_DEFINITION], target, ordinal);
                    break;
                }
            }
        }
    }
    if ((meta[PM_MODE] == PMODE_LOYALTY_X || meta[PM_MODE] == PMODE_CAST_X ||
            meta[PM_MODE] == PMODE_SPELL_COST || meta[PM_MODE] == PMODE_HYBRID_CHOOSE) &&
        family == PF_SELECT) {
        // Retained scalar SELECT: source-card role is the actual spell/activation source;
        // q5 is the chosen amount, never an object slot or native ability ID.
        f[5] = target;
    }
    if (meta[PM_MODE] == PMODE_SPELL_COST && family == PF_SELECT) {
        f[12] = meta[PM_COUNT];
    }
    if (meta[PM_MODE] == PMODE_HYBRID_CHOOSE && family == PF_SELECT) {
        f[4] = source;
        f[5] = 0;
    }
    if (meta[PM_MODE] == PMODE_CAST_TARGET && source_slot > 0 && source_slot < slots &&
        objects[source_slot * OBJECT_WORDS + F_DEFINITION] == 106570) {
        f[12] = records[PCT_SELECTED_MODES];
        f[13] = records[PCT_CURSOR];
    }
    if (meta[PM_MODE] == PMODE_ACTIVATION_TARGET) {
        if (records[PA_CONTEXT_SHAPE] & PA_SHAPE_VARIABLE) {
            f[12] = records[PA_CONTEXT_CHOSEN_X]; // Retained Chandra chosen-X target context.
        }
        if (records[PA_CONTEXT_SHAPE] & PA_SHAPE_PAIR) {
            // Pair-role context for mode 52.
            f[13] = records[PA_CONTEXT_COMPONENT];
            f[14] = records[PA_CONTEXT_COMPONENT] == 2 && records[PA_CONTEXT_PRIMARY] > 0 &&
                            records[PA_CONTEXT_PRIMARY] < slots
                        ? indices[records[PA_CONTEXT_PRIMARY]]
                        : 0;
            f[15] = 1;
        }
    }
    f[7] = source_index ? objects[source_slot * OBJECT_WORDS + F_OWNER] != actor : 0;
    f[8] = target_index ? objects[target_slot * OBJECT_WORDS + F_OWNER] != actor : 0;
    if (family == PF_DAMAGE) {
        f[5] = target;
        f[6] = damage.total - target;
        f[8] = damage_target ? objects[damage_target * OBJECT_WORDS + F_OWNER] != actor : 0;
        f[10] = damage.source > 0 && damage.source < slots ? indices[damage.source] : 0;
    }
    bool damage_player = family == PF_DAMAGE && damage.second < 0;
    bool target_player = family == PF_TARGET &&
                         (source == TARGET_SELECTION_PLAYER0 || source == TARGET_SELECTION_PLAYER1);
    bool player = damage_player || target_player ||
                  (family == PF_ASSIGN && meta[PM_KIND] == 1 && target == 0);
    if (player) {
        f[8] = (damage_player      ? -damage.second - 1
                   : target_player ? TARGET_SELECTION_PLAYER0 - source
                                   : 1 - header[H_ACTIVE]) != actor;
    }
    f[9] = player ? 2 : target_index ? 1 : 0;
    policy_project_stack_target(header, objects, all_stack + game * QUEUE * FRAME_WORDS, indices,
        meta[PM_MODE], family, source, actor, slots, f);
    if (meta[PM_MODE] == PMODE_COPY_TARGET &&
        (records[PR_FILTER] > 1 || (family == PF_TARGET && source <= -4))) {
        // Three target roles, so negative ability targets do not collapse into
        // the physical/player roles 0/1, which keep their features. Native
        // instances stay only in private handles and the structured-prior
        // operand, never in float features.
        f[12] = records[PR_FILTER];
        f[13] = TARGET_ROLES;
        if (family == PF_TARGET && source <= -4) {
            f[9] = 3;
        }
    }
    if (meta[PM_KIND] == POLICY_LOOK_KIND && meta[PM_CURSOR] > 0) {
        const int *prefix = all_records + game * POLICY_RECORD_WORDS;
        f[12] =
            int(prefix[LP_FIRST_DESTINATION] == 1) + 2 * int(prefix[LP_SECOND_DESTINATION] == 1);
    }
    if ((meta[PM_KIND] && (meta[PM_KIND] != POLICY_LOOK_KIND || meta[PM_CURSOR] > 0)) ||
        meta[PM_MODE] == PMODE_DISCARD) {
        f[13] = meta[PM_CURSOR];
        f[14] = meta[PM_COUNT];
        f[15] = meta[PM_KIND];
    }
    if (meta[PM_KIND] == POLICY_PAYMENT_KIND && records[3] >= 0) {
        f[5] = family == PF_PAY ? meta[PM_CURSOR] : 0;
        f[6] = family == PF_PAY && target >= 16 ? target / 16 : 0;
        f[12] = meta[PM_COUNT] - meta[PM_CURSOR];
        f[13] = meta[PM_CURSOR];
        f[14] = meta[PM_COUNT];
        f[15] = 2; // Explicit atomic native-plan prefix grammar.
    }
    if (meta[PM_KIND] == POLICY_PAYMENT_KIND && records[3] < 0) {
        f[13] = f[14] = f[15] = 0;
        if (meta[PM_MODE] == PMODE_WARD_SACRIFICE) {
            f[12] = meta[PM_COUNT] - meta[PM_CURSOR];
            f[13] = meta[PM_COUNT];
            f[14] = meta[PM_CURSOR];
            f[15] = 1;
        }
    }
    if (meta[PM_KIND] == POLICY_DAMAGE_KIND) {
        const int *prefix = all_records + game * POLICY_RECORD_WORDS;
        f[12] = prefix[DP_RESERVED];
        f[13] = prefix[DP_CURSOR];
        f[14] = prefix[DP_COUNT];
        f[15] = POLICY_DAMAGE_VERSION;
    }
    bool proliferate_player =
        meta[PM_MODE] == PMODE_PROLIFERATE && family == PF_SELECT &&
        (source == TARGET_SELECTION_PLAYER0 || source == TARGET_SELECTION_PLAYER1);
    if (meta[PM_MODE] == PMODE_PROLIFERATE) {
        bool selected_permanent = family == PF_SELECT && source > 0 && source < slots;
        for (int counter = 0; counter < 7; ++counter) {
            f[4 + counter] =
                selected_permanent ? objects[source * OBJECT_WORDS + F_COUNTERS + counter] : 0;
        }
        if (proliferate_player) {
            int player = TARGET_SELECTION_PLAYER0 - source;
            for (int counter = 0; counter < 4; ++counter) {
                f[4 + counter] = header[H_PLAYER_COUNTER0_POISON + player * 5 + counter];
            }
            f[11] = header[H_PLAYER_COUNTER0_POISON + player * 5 + 4];
            f[8] = player != actor;
            f[9] = 2;
            f[10] = 0;
        }
        f[12] = records[PPR_DOMAIN + PQ_REMAINING];
        f[13] = records[PL_INITIAL_TOTAL];
        int selected_players = records[PPR_DOMAIN + PQ_SELECTED_PLAYERS];
        f[14] = records[PPR_DOMAIN + PQ_SELECTED_PERMANENTS] + (selected_players & 1) +
                ((selected_players >> 1) & 1);
        f[15] = proliferate_player ? 2 : 1;
    }
    __syncthreads();
    cards[game * POLICY_OFFERS + item] = 0;
    mask[game * POLICY_OFFERS + item] = false;
    families[game * POLICY_OFFERS + item] = 0;
    sources[game * POLICY_OFFERS + item] = 0;
    for (int key = 0; key < 5; ++key) {
        handles[(game * POLICY_OFFERS + item) * 5 + key] = 0;
    }
    __syncthreads();
    if (valid[item]) {
        int rank = 0;
        for (int other = 0; other < POLICY_OFFERS; ++other) {
            if (!valid[other]) {
                continue;
            }
            bool less = ids[other] < ids[item], equal = ids[other] == ids[item];
            for (int key = 0; key < 11 && equal; ++key) {
                if (q[other * 16 + key] != f[key]) {
                    less = q[other * 16 + key] < f[key];
                    equal = false;
                }
            }
            rank += less || (equal && other < item);
        }
        cards[game * POLICY_OFFERS + rank] = ids[item];
        mask[game * POLICY_OFFERS + rank] = true;
        families[game * POLICY_OFFERS + rank] = family;
        // Structured-prior identities are distinct from native handles.
        int prior_source = source;
        if (family == PF_MODE && ids[item] == 106570) {
            prior_source = source < 0 ? source : -(1 << (target - 1));
        } else if (family == PF_ORDER) {
            prior_source = -target;
        } else if (meta[PM_MODE] == PMODE_CHOOSE_SUBJECT_KEYWORD && family == PF_SELECT) {
            prior_source = policy_scalar_keyword_operand(target);
        } else if (meta[PM_MODE] == PMODE_LIFE_PAYMENT) {
            prior_source = family == PF_SELECT ? target : 0;
        } else if ((meta[PM_MODE] == PMODE_LOYALTY_X || meta[PM_MODE] == PMODE_CAST_X ||
                       meta[PM_MODE] == PMODE_SPELL_COST || meta[PM_MODE] == PMODE_HYBRID_CHOOSE) &&
                   family == PF_SELECT) {
            prior_source = meta[PM_MODE] == PMODE_HYBRID_CHOOSE ? source : target;
        } else if (meta[PM_MODE] == PMODE_CHOOSE_TYPE && family == PF_SELECT) {
            prior_source = policy_creature_type_operands[source - CREATURE_TYPE_ID_FIRST];
        } else if (proliferate_player) {
            prior_source = 257 + TARGET_SELECTION_PLAYER0 - source;
        } else if ((meta[PM_MODE] == PMODE_CAST_TARGET || meta[PM_MODE] == PMODE_COPY_TARGET) &&
                   family == PF_TARGET && source <= -4) {
            prior_source =
                source + 3; // Retained ability instance, native handle stays -3-instance.
        } else if (target_player) {
            prior_source = 257 + TARGET_SELECTION_PLAYER0 - source;
        }
        sources[game * POLICY_OFFERS + rank] = prior_source;
        for (int key = 0; key < 16; ++key) {
            features[(game * POLICY_OFFERS + rank) * 16 + key] = f[key];
        }
        int *handle = handles + (game * POLICY_OFFERS + rank) * 5;
        handle[0] = meta[PM_REQUEST];
        handle[1] = actor;
        handle[2] = family;
        handle[3] = source;
        handle[4] = target;
    }
    if (item == 0) {
        for (int key = 0; key < 16; ++key) {
            context[game * 16 + key] = 0;
        }
        float *c = context + game * 16;
        c[0] = policy_phase(header);
        c[1] = header[H_TURN];
        c[2] = header[H_LIFE0 + actor];
        c[3] = header[H_LIFE0 + 1 - actor];
        for (int slot = 1; slot < slots; ++slot) {
            const int *object = objects + slot * OBJECT_WORDS;
            if (object[F_OWNER] < 0 || object[F_OWNER] > 1) {
                continue;
            }
            int opponent = object[F_OWNER] != actor;
            if (object[F_ZONE] == Z_HAND) {
                c[4 + opponent] += 1;
            }
            if (object[F_ZONE] == Z_LIBRARY) {
                c[6 + opponent] += 1;
            }
        }
        for (int color = 0; color < 6; ++color) {
            c[8 + color] = policy_mana_project_pool(header, all_mana + game * MANA_WORDS,
                all_restricted_mana + game * RESTRICTED_MANA_WORDS,
                all_mana_control + game * MC_WORDS,
                all_mana_reservations + game * POLICY_COST_UNITS * MR_WORDS, actor, color);
        }
        c[14] = header[H_STACK_COUNT];
        c[15] = formats[game];
        seats[game] = actor;
        status[game] = header[H_ERROR] ? 3 : header[H_MODE] == M_FINISHED ? 2 : meta[PM_STATUS];
        errors[game] = header[H_ERROR] ? header[H_ERROR] : meta[PM_ERROR];
        steps[game] = header[H_STEPS];
        episode_out[game] = episodes[game];
        for (int player = 0; player < 2; ++player) {
            draw_counts[game * 2 + player] = header[H_GAMEPLAY_DRAWN0 + player];
            rewards[game * 2 + player] = header[H_MODE] == M_FINISHED && header[H_WINNER] >= 0
                                             ? (header[H_WINNER] == player ? 1 : -1)
                                             : 0;
        }
        kind_out[game] = meta[PM_KIND];
        decision_ids[game] = meta[PM_DECISION_ID];
        semantic_out[game] = meta[PM_SEMANTIC_DECISIONS];
        components_out[game] = meta[PM_COMPONENTS];
    }
}
