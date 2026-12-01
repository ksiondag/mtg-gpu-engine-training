// Shared proposal/funding/payment transport. Static shape is constructor coverage;
// native preflight and complete witnesses remain the only legality authority.
// Every maintained modal target shape uses the same native completion service.
__device__ bool policy_spell_declaration_supported(const int *row) {
    return row[SPELL_MODE_SELECTED_MODES] && !row[SPELL_MODE_TRIGGER_PARENT];
}

__device__ bool policy_paid_activation_profile(const int *profile) {
    return profile[ACTIVATION_IMPLEMENTED] && profile[ACTIVATION_ABILITY] > 0 &&
           POLICY_ACTIVATION_ORIGIN_SUPPORTED(profile) &&
           (POLICY_PAID_ACTIVATION_HAS_MANA(profile) ||
               profile[ACTIVATION_SELECTED_SACRIFICE_TYPES] ||
               profile[ACTIVATION_SELECTED_DISCARD] || profile[ACTIVATION_SELECTED_TAP_COUNT]) &&
           !POLICY_PAID_ACTIVATION_EXCLUDED(profile);
}

__device__ bool policy_announcement_binding(const int *objects, const int *activations,
    int activation_count, const int *request, const int *binding, int actor, int slots) {
    int slot = request[ANN_SLOT];
    if (slot <= 0 || slot >= slots) {
        return false;
    }
    const int *object = objects + slot * OBJECT_WORDS;
    if (object[F_INCARNATION] != request[ANN_INCARNATION] ||
        object[F_DEFINITION] != binding[AB_DEFINITION]) {
        return false;
    }
    if (request[ANN_KIND] == ANN_KIND_CAST) {
        // Origin tags bind the frozen source zone, not permission. Native
        // preflight owns current prepared/linked/duration/controller authority.
        int profile = binding[AB_PROFILE];
        return (profile == -1 && object[F_ZONE] == Z_HAND && object[F_OWNER] == actor) ||
               (profile == POLICY_GRAVEYARD_CAST_PROFILE && object[F_ZONE] == Z_GRAVEYARD &&
                   object[F_OWNER] == actor) ||
               ((profile == POLICY_EXILE_CAST_PROFILE ||
                    profile == POLICY_RESOLUTION_CAST_PROFILE) &&
                   object[F_ZONE] == Z_EXILE);
    }
    int index = binding[AB_PROFILE];
    if (request[ANN_KIND] != ANN_KIND_ACTIVATE || index < 0 || index >= activation_count) {
        return false;
    }
    const int *profile = activations + index * ACTIVATION_WORDS;
    return policy_paid_activation_profile(profile) && object[F_ZONE] == profile[ACTIVATION_ZONE] &&
           (object[F_ZONE] == Z_BATTLEFIELD ? object[F_CONTROLLER] : object[F_OWNER]) == actor &&
           profile[ACTIVATION_DEFINITION] == binding[AB_DEFINITION] &&
           profile[ACTIVATION_ABILITY] == request[ANN_ABILITY];
}

// Compact proposal rows are private transport, independent of physical slots.
__device__ bool policy_append_announcement(int *meta, int *requests, int *players, bool *targeted,
    int *bindings, int &count, const int *object, int slot, int kind, int profile, int ability,
    bool targeting, int base_cost = 0) {
    if (count == POLICY_OFFERS) {
        policy_fault(meta, 9008);
        return false;
    }
    int *request = requests + count * ANNOUNCEMENT_WORDS;
    int *binding = bindings + count * AB_WORDS;
    request[ANN_KIND] = kind;
    request[ANN_SLOT] = slot;
    request[ANN_INCARNATION] = object[F_INCARNATION];
    request[ANN_ABILITY] = ability;
    request[ANN_MANA_CHOICE] = -1;
    request[ANN_BASE_COST] = base_cost;
    players[count] = meta[PM_ACTOR];
    targeted[count] = targeting;
    binding[AB_DEFINITION] = object[F_DEFINITION];
    binding[AB_PROFILE] = profile;
    ++count;
    return true;
}

// Expand every public finite base independently. A free branch is only a
// proposal; native current permissions/counts and exact cost preflight admit it.
__device__ bool policy_append_spell_costs(int *meta, int *requests, int *players, bool *targeted,
    int *bindings, int &count, const int *object, const int *card, int slot, int mode,
    bool targeting, int profile = -1, int resolution_base = 0) {
    bool forced = profile == POLICY_RESOLUTION_CAST_PROFILE;
    if (forced && resolution_base) {
        // This producer has one forced base permission, not an optional S6
        // model choice. Native preflight still admits the actual proposal.
        return policy_append_announcement(meta, requests, players, targeted, bindings, count,
            object, slot, ANN_KIND_CAST, profile, mode, targeting, resolution_base);
    }
    // Graveyard has two independent native alternatives. Neither the default
    // preference nor the first admission witness may choose for the model.
    if (profile == POLICY_GRAVEYARD_CAST_PROFILE) {
        for (int option = FLASHBACK_OPTION_INTRINSIC; option <= FLASHBACK_OPTION_MANA_COST_GRANT;
            ++option) {
            int row = count;
            if (!policy_append_announcement(meta, requests, players, targeted, bindings, count,
                    object, slot, ANN_KIND_CAST, profile, mode, targeting)) {
                return false;
            }
            requests[row * ANNOUNCEMENT_WORDS + ANN_FLASHBACK_OPTION] = option;
        }
        return true;
    }
    int descriptor = card[CARD_TWO_BRID];
    int variants = 1;
    for (int color = 0; color < 5; ++color) {
        int symbols = (descriptor >> (6 * color)) & 63;
        if (symbols > 1 || variants > POLICY_OFFERS / (symbols + 1)) {
            policy_fault(meta, 9008);
            return false;
        }
        variants *= symbols + 1;
    }
    for (int variant = 0; variant < variants + int(!forced); ++variant) {
        int row = count;
        if (!policy_append_announcement(meta, requests, players, targeted, bindings, count, object,
                slot, ANN_KIND_CAST, profile, mode, targeting)) {
            return false;
        }
        int *request = requests + row * ANNOUNCEMENT_WORDS;
        request[ANN_BASE_COST] = variant == variants;
        int remaining = variant, selected = 0;
        if (variant != variants) {
            for (int color = 0; color < 5; ++color) {
                int radix = ((descriptor >> (6 * color)) & 63) + 1;
                selected |= (remaining % radix) << (6 * color);
                remaining /= radix;
            }
        }
        request[ANN_TWO_BRID_COLORED] = selected;
    }
    return true;
}

// Bind retained participant identities before refreshed native admission can
// report a different diagnostic for the replacement object. This validates only
// the existing prefix lease; native queries still own all current legality.
__device__ bool policy_cast_participant_identity(const int *objects, const int *state,
    const int *domain, bool tap_pair, bool frozen, int slots) {
    if (tap_pair && state[CP_TAP_FIRST_SLOT]) {
        int first = state[CP_TAP_FIRST_SLOT];
        if (first <= 0 || first >= slots ||
            objects[first * OBJECT_WORDS + F_INCARNATION] != state[CP_TAP_FIRST_INCARNATION] ||
            objects[first * OBJECT_WORDS + F_DEFINITION] != state[CP_TAP_FIRST_DEFINITION]) {
            return false;
        }
    }
    if (frozen) {
        for (int candidate = 0; candidate < slots; ++candidate) {
            const int *entry = domain + candidate * PD_COST_WORDS;
            if (entry[PD_COST_ACCEPTED] &&
                entry[PD_COST_DEFINITION] != objects[candidate * OBJECT_WORDS + F_DEFINITION]) {
                return false;
            }
        }
    }
    return true;
}

__device__ void policy_cast_participant_guard(const int *headers, const int *objects,
    const int *activations, int activation_count, const int *states, const int *domains,
    int *all_meta, int game, int slots) {
    const int *h = headers + game * HEADER_WORDS;
    const int *state = states + game * CP_WORDS;
    int *meta = all_meta + game * PM_WORDS;
    if (meta[PM_ERROR] || meta[PM_STATUS] != 1 || h[H_MODE] != M_PRIORITY ||
        h[H_COMMAND] != h[H_COMMAND_COUNT] || state[CP_KIND] != ANN_KIND_ACTIVATE ||
        state[CP_TARGETING] != 2 ||
        (meta[PM_MODE] != PMODE_ACTIVATION_COST && meta[PM_MODE] != PMODE_ACTIVATION_DISCARD)) {
        return;
    }
    int profile = state[CP_PROFILE];
    if (profile < 0 || profile >= activation_count) {
        // The full component validator owns malformed profile/source bindings.
        return;
    }
    if (!policy_cast_participant_identity(objects + (long long)game * slots * OBJECT_WORDS, state,
            domains + game * slots * PD_COST_WORDS,
            activations[profile * ACTIVATION_WORDS + ACTIVATION_SELECTED_TAP_COUNT] != 0,
            meta[PM_OFFER_COUNT] != 0, slots)) {
        policy_fault(meta, 9002);
    }
}

extern "C" __global__ void policy_cast_requests(const int *headers, const int *all_objects,
    const int *definitions, int definition_count, const int *activations, int activation_count,
    const int *spell_modes, int spell_mode_count, int *all_meta, int *all_requests,
    int *all_players, bool *all_targeted, int *all_bindings, int *all_lease, const int *states,
    const int *participant_domains, int games, int slots) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    policy_cast_participant_guard(headers, all_objects, activations, activation_count, states,
        participant_domains, all_meta, game, slots);
    const int *h = headers + game * HEADER_WORDS;
    int *meta = all_meta + game * PM_WORDS;
    int *lease = all_lease + game * AL_WORDS;
    if (!policy_cast_window(h) || h[H_COMMAND] != h[H_COMMAND_COUNT] || meta[PM_ERROR] ||
        !policy_cast_root_mode(meta[PM_MODE]) || meta[PM_STATUS] != 1) {
        return;
    }
    if (lease[AL_REQUEST] == meta[PM_REQUEST] && lease[AL_STEPS] == h[H_STEPS] &&
        lease[AL_ACTOR] == meta[PM_ACTOR]) {
        // Reusing proposals must not defer their frozen source/ability binding
        // until after refreshed native admission can publish a coverage fault.
        // The complete menu uses this same binding helper, not policy legality.
        if (lease[AL_PREPARED]) {
            if (lease[AL_COUNT] < 0 || lease[AL_COUNT] > POLICY_OFFERS) {
                policy_fault(meta, 9008);
                return;
            }
            const int *objects = all_objects + (long long)game * slots * OBJECT_WORDS;
            const int *requests = all_requests + game * POLICY_OFFERS * ANNOUNCEMENT_WORDS;
            const int *bindings = all_bindings + game * POLICY_OFFERS * AB_WORDS;
            for (int row = 0; row < lease[AL_COUNT]; ++row) {
                const int *request = requests + row * ANNOUNCEMENT_WORDS;
                if (request[ANN_KIND] &&
                    !policy_announcement_binding(objects, activations, activation_count, request,
                        bindings + row * AB_WORDS, meta[PM_ACTOR], slots)) {
                    policy_fault(meta, 9002);
                    return;
                }
            }
        }
        return;
    }
    lease[AL_REQUEST] = meta[PM_REQUEST];
    lease[AL_STEPS] = h[H_STEPS];
    lease[AL_ACTOR] = meta[PM_ACTOR];
    lease[AL_PREPARED] = 0;
    lease[AL_COUNT] = 0;
    int *requests = all_requests + game * POLICY_OFFERS * ANNOUNCEMENT_WORDS;
    int *players = all_players + game * POLICY_OFFERS;
    bool *targeted = all_targeted + game * POLICY_OFFERS;
    int *bindings = all_bindings + game * POLICY_OFFERS * AB_WORDS;
    for (int row = 0; row < POLICY_OFFERS; ++row) {
        for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
            requests[row * ANNOUNCEMENT_WORDS + word] = 0;
        }
        players[row] = meta[PM_ACTOR];
        targeted[row] = false;
        bindings[row * AB_WORDS + AB_DEFINITION] = 0;
        bindings[row * AB_WORDS + AB_PROFILE] = -1;
        bindings[row * AB_WORDS + AB_ADMITTED] = 0;
    }
    for (int slot = 1; slot < slots; ++slot) {
        const int *object = all_objects + ((long long)game * slots + slot) * OBJECT_WORDS;
        bool resolution = policy_resolution_cast_kind(h);
        bool hand = object[F_ZONE] == Z_HAND && object[F_OWNER] == meta[PM_ACTOR];
        bool graveyard = object[F_ZONE] == Z_GRAVEYARD && object[F_OWNER] == meta[PM_ACTOR];
        bool exile = object[F_ZONE] == Z_EXILE;
        // Native imports represent a known public face by a positive definition.
        // Do not inspect another player's hand/library or an opaque exile face.
        bool cast_source = resolution ? policy_resolution_cast_source(h, object, slot)
                                      : hand || graveyard || exile;
        int cast_profile = resolution  ? POLICY_RESOLUTION_CAST_PROFILE
                           : graveyard ? POLICY_GRAVEYARD_CAST_PROFILE
                           : exile     ? POLICY_EXILE_CAST_PROFILE
                                       : -1;
        bool controlled = object[F_ZONE] == Z_BATTLEFIELD ? object[F_CONTROLLER] == meta[PM_ACTOR]
                                                          : object[F_OWNER] == meta[PM_ACTOR];
        if (resolution && cast_source && (object[F_DEFINITION] <= 0 || object[F_OWNER] < 0)) {
            policy_fault(meta, 9008);
            return;
        }
        if ((!cast_source && !controlled) ||
            (resolution ? !cast_source
                        : !cast_source && !POLICY_ACTIVATION_SOURCE_ZONE(object[F_ZONE])) ||
            object[F_DEFINITION] <= 0) {
            continue;
        }
        int index = policy_definition(definitions, definition_count, object[F_DEFINITION]);
        if (resolution && cast_source && index < 0) {
            policy_fault(meta, 9008);
            return;
        }
        if (cast_source && index >= 0) {
            const int *card = definitions + index * CARD_WORDS;
            if (graveyard && card[CARD_KIND] != CARD_KIND_INSTANT &&
                card[CARD_KIND] != CARD_KIND_SORCERY) {
                cast_source = false;
            }
            if (cast_source && card[CARD_KIND] >= CARD_KIND_CREATURE &&
                card[CARD_KIND] <= CARD_KIND_SORCERY &&
                (!card[CARD_X_SYMBOLS] || policy_spell_x_definition(object[F_DEFINITION]))) {
                bool modal = false;
                for (int mode = 0; mode < spell_mode_count; ++mode) {
                    const int *declaration = spell_modes + mode * SPELL_MODE_WORDS;
                    if (!spell_declaration_matches(declaration, object[F_DEFINITION])) {
                        continue;
                    }
                    modal = true;
                    // Each exact finite cost keeps its declaration. The shared
                    // native CAST-role service certifies complete target witnesses.
                    if (policy_spell_declaration_supported(declaration) &&
                        !policy_append_spell_costs(meta, requests, players, targeted, bindings,
                            lease[AL_COUNT], object, card, slot, declaration[SPELL_MODE_SELECTION],
                            declaration[SPELL_MODE_TARGET_FILTER] != 0, cast_profile,
                            resolution && h[H_CHOICE_KIND] == CHOICE_KIND_RESOLUTION_COPY_CAST)) {
                        return;
                    }
                }
                int ordinary = spell_target_declaration_index(
                    spell_modes, spell_mode_count, object[F_DEFINITION], 0);
                bool ordinary_target =
                    ordinary >= 0
                        ? spell_modes[ordinary * SPELL_MODE_WORDS + SPELL_MODE_TARGET_FILTER] != 0
                        : card[CARD_TARGET_FILTER] != 0;
                if (!modal &&
                    !policy_append_spell_costs(meta, requests, players, targeted, bindings,
                        lease[AL_COUNT], object, card, slot, 0, ordinary_target, cast_profile,
                        resolution && h[H_CHOICE_KIND] == CHOICE_KIND_RESOLUTION_COPY_CAST)) {
                    return;
                }
            }
        }
        if (resolution || !controlled) {
            continue;
        }
        for (int profile = 0; profile < activation_count; ++profile) {
            const int *ability = activations + profile * ACTIVATION_WORDS;
            if (ability[ACTIVATION_DEFINITION] == object[F_DEFINITION] &&
                ability[ACTIVATION_ZONE] == object[F_ZONE] &&
                policy_paid_activation_profile(ability) &&
                !policy_append_announcement(meta, requests, players, targeted, bindings,
                    lease[AL_COUNT], object, slot, ANN_KIND_ACTIVATE, profile,
                    ability[ACTIVATION_ABILITY], ability[ACTIVATION_TARGET_FILTER] != 0)) {
                return;
            }
        }
    }
}

// Rebuilt from immutable profiles and frozen proposals on every prepare, including
// after checkpoint restoration. Ordinary zero-cost activations still undergo the
// complete native query and do not invent a staged zero-cost invoice.
extern "C" __global__ void policy_cast_staged_flags(const int *requests, const int *bindings,
    const int *activations, int activation_count, bool *staged, const int *states,
    int *participant_selector, int *target_selector, int games) {
    int row = blockIdx.x * blockDim.x + threadIdx.x;
    if (row >= games * POLICY_OFFERS) {
        return;
    }
    if (!(row % POLICY_OFFERS)) {
        const int *state = states + (row / POLICY_OFFERS) * CP_WORDS;
        int *selector = target_selector + (row / POLICY_OFFERS) * 3;
        selector[0] = state[CP_TARGETING] == 1 ? state[CP_SELECTED_REQUEST] : -1;
        bool cast_target = state[CP_TARGETING] == 1 && state[CP_KIND] == ANN_KIND_CAST;
        selector[1] = cast_target ? state[CP_TARGET_ROLE] : 0;
        selector[2] = cast_target ? state[CP_TARGET_FROZEN_ROLES] : 0;
        int index = state[CP_PROFILE];
        bool discard = index >= 0 && index < activation_count &&
                       activations[index * ACTIVATION_WORDS + ACTIVATION_SELECTED_DISCARD];
        participant_selector[row / POLICY_OFFERS] =
            state[CP_TARGETING] == 2 && !discard &&
                    !(index >= 0 && index < activation_count &&
                        activations[index * ACTIVATION_WORDS + ACTIVATION_SELECTED_TAP_COUNT])
                ? state[CP_SELECTED_REQUEST]
                : -1;
    }
    int profile = bindings[row * AB_WORDS + AB_PROFILE];
    staged[row] = requests[row * ANNOUNCEMENT_WORDS + ANN_KIND] != ANN_KIND_ACTIVATE ||
                  profile < 0 || profile >= activation_count ||
                  POLICY_PAID_ACTIVATION_HAS_MANA(activations + profile * ACTIVATION_WORDS);
}

// Materialize only the active discard constructor's root-funded native witness.
// The chosen target is retained independently of its provisional admission target.
extern "C" __global__ void policy_cast_discard_requests(const int *headers, const int *activations,
    int activation_count, const int *witnesses, const int *states, int *requests, int *players,
    int *selectors, int *target_selectors, int games) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    const int *header = headers + game * HEADER_WORDS;
    const int *state = states + game * CP_WORDS;
    int *request = requests + game * ANNOUNCEMENT_WORDS;
    for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
        request[word] = 0;
    }
    selectors[game] = target_selectors[game] = -1;
    players[game] = state[CP_ACTOR];
    int profile = state[CP_PROFILE], row = state[CP_SELECTED_REQUEST];
    if (header[H_MODE] != M_PRIORITY || header[H_COMMAND] != header[H_COMMAND_COUNT] ||
        (state[CP_TARGETING] != 1 && state[CP_TARGETING] != 2) || profile < 0 ||
        profile >= activation_count || row < 0 || row >= POLICY_OFFERS ||
        !activations[profile * ACTIVATION_WORDS + ACTIVATION_SELECTED_DISCARD]) {
        return;
    }
    const int *witness = witnesses + (game * POLICY_OFFERS + row) * ANNOUNCEMENT_WORDS;
    for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
        request[word] = witness[word];
    }
    if (state[CP_TARGETING] == 1) {
        target_selectors[game] = 0;
    } else {
        selectors[game] = 0;
        if (activations[profile * ACTIVATION_WORDS + ACTIVATION_TARGET_FILTER]) {
            request[ANN_TARGET] = state[CP_TARGET_SLOT];
            request[ANN_TARGET_INCARNATION] = state[CP_TARGET_INCARNATION];
        }
    }
}

// Reuse consumed hand scratch, with a separate typed pair query contract.
// The admission pair is only an existence witness; actual first/second are chosen.
extern "C" __global__ void policy_cast_tap_requests(const int *headers, const int *activations,
    int activation_count, const int *witnesses, const int *states, int *requests, int *players,
    int *first_selectors, int *second_selectors, int games) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    const int *header = headers + game * HEADER_WORDS;
    const int *state = states + game * CP_WORDS;
    int *request = requests + game * ANNOUNCEMENT_WORDS;
    for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
        request[word] = 0;
    }
    first_selectors[game] = second_selectors[game] = -1;
    players[game] = state[CP_ACTOR];
    int profile = state[CP_PROFILE], row = state[CP_SELECTED_REQUEST];
    if (header[H_MODE] != M_PRIORITY || header[H_COMMAND] != header[H_COMMAND_COUNT] ||
        state[CP_TARGETING] != 2 || profile < 0 || profile >= activation_count || row < 0 ||
        row >= POLICY_OFFERS ||
        !activations[profile * ACTIVATION_WORDS + ACTIVATION_SELECTED_TAP_COUNT]) {
        return;
    }
    const int *witness = witnesses + (game * POLICY_OFFERS + row) * ANNOUNCEMENT_WORDS;
    for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
        request[word] = witness[word];
    }
    if (state[CP_TAP_FIRST_SLOT]) {
        request[ANN_TAP_FIRST_SLOT] = state[CP_TAP_FIRST_SLOT];
        request[ANN_TAP_FIRST_INCARNATION] = state[CP_TAP_FIRST_INCARNATION];
        second_selectors[game] = 0;
    } else {
        first_selectors[game] = 0;
    }
}

extern "C" __global__ void policy_source_requests(const int *headers, const int *objects,
    const int *activations, int activation_count, int *requests, int *players, int games,
    int slots) {
    int row = blockIdx.x * blockDim.x + threadIdx.x;
    if (row >= games * slots * MANA_TYPE_COUNT) {
        return;
    }
    int game = row / (slots * MANA_TYPE_COUNT), slot = (row / MANA_TYPE_COUNT) % slots,
        variant = row % MANA_TYPE_COUNT;
    const int *h = headers + game * HEADER_WORDS;
    const int *o = objects + ((long long)game * slots + slot) * OBJECT_WORDS;
    int *request = requests + row * ANNOUNCEMENT_WORDS;
    for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
        request[word] = 0;
    }
    players[row] = h[H_PRIORITY];
    if (!slot || (h[H_MODE] != M_PRIORITY && h[H_MODE] != M_ANNOUNCEMENT) ||
        h[H_COMMAND] != h[H_COMMAND_COUNT] || o[F_ZONE] != Z_BATTLEFIELD ||
        o[F_CONTROLLER] != h[H_PRIORITY] || o[F_DEFINITION] <= 0) {
        return;
    }
    const int *selected = nullptr;
    for (int index = 0; index < activation_count; ++index) {
        const int *rule = activations + index * ACTIVATION_WORDS;
        if (rule[ACTIVATION_DEFINITION] == o[F_DEFINITION] && rule[ACTIVATION_MANA] &&
            rule[ACTIVATION_IMPLEMENTED]) {
            // Multiple/granted profiles need a wider proposer; never pick one silently.
            if (selected) {
                return;
            }
            selected = rule;
        }
    }
    if (!selected) {
        return;
    }
    int choices = selected[ACTIVATION_COLOR_CHOICES];
    if (choices ? !(choices & (1 << variant)) : variant != 0) {
        return;
    }
    request[ANN_KIND] = ANN_KIND_ACTIVATE;
    request[ANN_SLOT] = slot;
    request[ANN_INCARNATION] = o[F_INCARNATION];
    request[ANN_ABILITY] = selected[ACTIVATION_ABILITY];
    request[ANN_MANA_CHOICE] = choices ? variant : -1;
}

extern "C" __global__ void policy_source_masks(const int *requests, const int *outcomes,
    const int *facts, int *masks, int *abilities, int *coverage, int games, int slots) {
    int row = blockIdx.x * blockDim.x + threadIdx.x;
    if (row >= games * slots) {
        return;
    }
    masks[row] = coverage[row] = 0;
    for (int color = 0; color < MANA_TYPE_COUNT; ++color) {
        abilities[row * MANA_TYPE_COUNT + color] = 0;
    }
    for (int variant = 0; variant < MANA_TYPE_COUNT; ++variant) {
        int at = row * MANA_TYPE_COUNT + variant;
        const int *request = requests + at * ANNOUNCEMENT_WORDS;
        const int *result = outcomes + at * 3;
        const int *production = facts + at * 5;
        if (!request[ANN_KIND]) {
            continue;
        }
        if (!result[0]) {
            if (result[1] != ERR_COMMAND && result[1] != ERR_STALE) {
                coverage[row] = -1;
            }
            continue;
        }
        if (production[0] < 0 || production[0] >= MANA_TYPE_COUNT || production[1] != 1 ||
            production[2] || production[3] || production[4]) {
            coverage[row] = -1;
            continue;
        }
        masks[row] |= 1 << production[0];
        abilities[row * MANA_TYPE_COUNT + production[0]] = request[ANN_ABILITY];
    }
}

// Expand a selected target-priced profile into ordinary announcement proposals.
// No legality or discount is computed here: the native invoice and full paid
// witness queries below own both. Root requests retain256 rows; derived target rows use the full physical domain.
extern "C" __global__ void policy_cost_target_requests(const int *headers, const int *objects,
    const int *activations, int activation_count, const int *root_requests, const int *root_players,
    const int *root_bindings, const int *states, int *requests, int *players, int *bindings,
    int *requested, int games, int slots) {
    int row = blockIdx.x * blockDim.x + threadIdx.x;
    if (row >= games * POLICY_CAST_TARGETS) {
        return;
    }
    int game = row / POLICY_CAST_TARGETS, candidate = row % POLICY_CAST_TARGETS;
    const int *state = states + game * CP_WORDS;
    int selected = state[CP_SELECTED_REQUEST], profile = state[CP_PROFILE];
    bool active = headers[game * HEADER_WORDS + H_MODE] == M_PRIORITY && state[CP_TARGETING] &&
                  state[CP_KIND] == ANN_KIND_ACTIVATE && selected >= 0 &&
                  selected < POLICY_OFFERS && profile >= 0 && profile < activation_count &&
                  activations[profile * ACTIVATION_WORDS + ACTIVATION_TARGET_COUNTER_REDUCTION];
    players[row] = active ? root_players[game * POLICY_OFFERS + selected] : 0;
    if (!candidate) {
        requested[game] = active;
    }
    // The explicit query guard makes stale inactive scratch unasked. Do not
    // clear tens of thousands of derived words in ordinary priority/payment.
    if (!active) {
        return;
    }
    int *request = requests + row * ANNOUNCEMENT_WORDS;
    for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
        request[word] = 0;
    }
    int *binding = bindings + row * AB_WORDS;
    for (int word = 0; word < AB_WORDS; ++word) {
        binding[word] = 0;
    }
    if (candidate >= slots + PLAYER_COUNT) {
        return;
    }
    const int *original = root_requests + (game * POLICY_OFFERS + selected) * ANNOUNCEMENT_WORDS;
    for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
        request[word] = original[word];
    }
    for (int word = 0; word < AB_WORDS; ++word) {
        binding[word] = root_bindings[(game * POLICY_OFFERS + selected) * AB_WORDS + word];
    }
    int target = candidate < slots ? candidate : TARGET_SELECTION_PLAYER0 - (candidate - slots);
    request[ANN_TARGET] = target;
    request[ANN_TARGET_INCARNATION] =
        target > 0 ? objects[((long long)game * slots + target) * OBJECT_WORDS + F_INCARNATION] : 0;
}

// Construct a complete witness proposal, then the ordinary native query validates it.
extern "C" __global__ void policy_cast_witness(const int *headers, const int *objects,
    const int *mana, const int *lots, const int *requests, const int *outcomes, const int *invoices,
    const int *activations, int activation_count, const int *bindings, const int *sources,
    const int *abilities, int *witnesses, int *payments, int *admissions, int games, int slots,
    const int *requested, int requested_only, int row_count) {
    int row = blockIdx.x * blockDim.x + threadIdx.x;
    if (row >= games * row_count) {
        return;
    }
    int game = row / row_count;
    // Target-priced and X component witnesses use the scheduling guard.
    // Root/selected-participant witnesses retain their original full behavior.
    if (requested_only && !requested[game]) {
        return;
    }
    const int *h = headers + game * HEADER_WORDS;
    const int *request = requests + row * ANNOUNCEMENT_WORDS;
    int *witness = witnesses + row * ANNOUNCEMENT_WORDS;
    for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
        witness[word] = 0;
    }
    admissions[row] = 0;
    if (!request[ANN_KIND] || !outcomes[row * 3] || !policy_cast_window(h)) {
        return;
    }
    int masks[POLICY_COST_UNITS], assignment[POLICY_COST_UNITS], pool[MANA_TYPE_COUNT];
    int count = policy_invoice_masks(invoices + row * 9, masks);
    if (!policy_unrestricted_pool(mana + game * MANA_WORDS, lots + game * RESTRICTED_MANA_WORDS,
            policy_cast_actor(h), nullptr, pool)) {
        admissions[row] = -1;
        return;
    }
    const int *supply = sources + game * slots;
    if (count < 0) {
        // An X invoice beyond our payment transport can still be proven
        // unfundable by a strict upper bound. Otherwise expose capacity.
        // This is not a funding proof: native preflight certifies positives.
        if (requested_only == 2 && request[ANN_KIND] == ANN_KIND_CAST) {
            const int *invoice = invoices + row * 9;
            long long units = invoice[0] + (long long)invoice[8], available = 0;
            for (int color = 0; color < MANA_TYPE_COUNT; ++color) {
                units += invoice[1 + color];
                available += pool[color];
            }
            for (int slot = 1; slot < slots; ++slot) {
                available += supply[slot] != 0;
            }
            if (units > available) {
                return;
            }
        }
        admissions[row] = -1;
        return;
    }
    int profile = bindings[row * AB_WORDS + AB_PROFILE];
    if (request[ANN_KIND] == ANN_KIND_ACTIVATE && (profile < 0 || profile >= activation_count)) {
        admissions[row] = -1;
        return;
    }
    int unavailable = request[ANN_KIND] == ANN_KIND_ACTIVATE && profile >= 0 &&
                              activations[profile * ACTIVATION_WORDS + ACTIVATION_TAP_COST]
                          ? request[ANN_SLOT]
                          : 0;
    if (!policy_fund(masks, count, 0, supply, slots, pool, 0, assignment, unavailable)) {
        return;
    }
    for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
        witness[word] = request[word];
    }
    witness[ANN_PLAN_START] = (row % row_count) * POLICY_COST_UNITS;
    int used = 0;
    for (int unit = 0; unit < count; ++unit) {
        int provider = assignment[unit];
        int color = provider < slots ? __ffs(masks[unit] & supply[provider]) - 1 : provider - slots;
        ++witness[ANN_WHITE + color];
        if (provider < slots) {
            int *payment = payments + ((long long)game * row_count * POLICY_COST_UNITS +
                                          witness[ANN_PLAN_START] + used++) *
                                          PAYMENT_SOURCE_WORDS;
            payment[PAY_SLOT] = provider;
            payment[PAY_INCARNATION] =
                objects[((long long)game * slots + provider) * OBJECT_WORDS + F_INCARNATION];
            payment[PAY_ABILITY] = abilities[(game * slots + provider) * MANA_TYPE_COUNT + color];
            payment[PAY_MANA_CHOICE] = color;
        }
    }
    witness[ANN_PLAN_COUNT] = used;
    admissions[row] = 1;
}

__device__ void policy_cast_command(int *h, int *meta, int *command, int kind, int actor) {
    h[H_ANNOUNCEMENT_COUNT] = 1;
    command[0] = kind;
    command[1] = 0;
    command[2] = actor;
    command[3] = kind == CMD_BEGIN_ANNOUNCEMENT ? 0 : h[H_ANNOUNCEMENT_FRAME];
    command[4] = 0;
    h[H_COMMAND] = 0;
    h[H_COMMAND_COUNT] = 1;
    meta[PM_STATUS] = 0;
}

// Freeze the actual provider/color domain, including provider lifetimes. A
// repeated observation/select revalidates this against fresh native source facts.
__device__ bool policy_payment_offer(int *meta, int *offers, int *domain, const int *objects,
    bool frozen, int expected, int &count, int source, int operand, int ability) {
    if (count == POLICY_OFFERS) {
        policy_fault(meta, 9008);
        return false;
    }
    int values[PY_WORDS] = {};
    values[PY_SOURCE] = source;
    values[PY_INCARNATION] = source ? objects[source * OBJECT_WORDS + F_INCARNATION] : 0;
    values[PY_DEFINITION] = source ? objects[source * OBJECT_WORDS + F_DEFINITION] : 0;
    values[PY_ABILITY] = ability;
    values[PY_OPERAND] = operand;
    for (int word = 0; word < PY_WORDS; ++word) {
        if (frozen && (count >= expected || domain[count * PY_WORDS + word] != values[word])) {
            policy_fault(meta, 9002);
            return false;
        }
        domain[count * PY_WORDS + word] = values[word];
    }
    offers[count * 3] = PF_PAY;
    offers[count * 3 + 1] = source;
    offers[count * 3 + 2] = operand;
    ++count;
    return true;
}

extern "C" __global__ void policy_cast_menu(int *headers, const int *objects, const int *mana,
    const int *lots, const int *stack, const int *cast_requests, const int *activations,
    int activation_count, int *all_bindings, int *all_bound_invoices, int *all_lease,
    int *all_domain, const int *invoices, const int *native_outcomes, const int *witnesses,
    const int *target_outcomes, int *all_target_domain, const int *target_native_outcomes,
    const int *target_funded_outcomes, const int *target_invoices, int *target_bound_invoices,
    const int *participant_outcomes, int *all_participant_domain, const int *discard_outcomes,
    const int *discard_target_outcomes, const int *tap_first_outcomes,
    const int *tap_second_outcomes, const int *sources, const int *abilities, int *states,
    int *all_meta, int *all_offers, int *all_announcements, int announcement_capacity,
    int *all_commands, int games, int slots, int selecting) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    // Only transport words below are mutable; gameplay changes use native commands.
    int *h = headers + game * HEADER_WORDS;
    int *meta = all_meta + game * PM_WORDS;
    int *state = states + game * CP_WORDS;
    if (meta[PM_ERROR] || h[H_COMMAND] != h[H_COMMAND_COUNT]) {
        return;
    }
    if (policy_cast_window(h) &&
        (meta[PM_MODE] == PMODE_CAST_MODE || meta[PM_MODE] == PMODE_CAST_X ||
            policy_spell_cost_mode(meta[PM_MODE]) || meta[PM_MODE] == PMODE_SPELL_COST ||
            meta[PM_MODE] == PMODE_HYBRID_CHOOSE)) {
        // Declaration/X prefixes retain their source/domain lease; targets and
        // native payment begin only after the actual component choice.
        return;
    }
    bool frozen = state[CP_MENU_REQUEST] == meta[PM_REQUEST] &&
                  state[CP_MENU_STEPS] == h[H_STEPS] && !state[CP_DIRTY] && meta[PM_STATUS] == 1;
    const int *objects_game = objects + (long long)game * slots * OBJECT_WORDS;
    int *lease = all_lease + game * AL_WORDS;
    int *bindings = all_bindings + game * POLICY_OFFERS * AB_WORDS;
    int *domain = all_domain + game * POLICY_OFFERS * PY_WORDS;
    int *offers = all_offers + game * POLICY_OFFERS * 3;
    if (lease[AL_COUNT] < 0 || lease[AL_COUNT] > POLICY_OFFERS) {
        policy_fault(meta, 9008);
        return;
    }
    if (state[CP_TARGETING]) {
        // Spell selection validates its leased handle before native BEGIN.
        // Paid activation targets additionally recheck the full frozen domain.
        bool activation = state[CP_KIND] == ANN_KIND_ACTIVATE;
        bool participant = state[CP_TARGETING] == 2;
        int index = state[CP_PROFILE];
        const int *profile = index >= 0 && index < activation_count
                                 ? activations + index * ACTIVATION_WORDS
                                 : nullptr;
        bool discard = profile && profile[ACTIVATION_SELECTED_DISCARD];
        bool tap_pair = profile && profile[ACTIVATION_SELECTED_TAP_COUNT];
        // Autonomous choices cannot borrow a recorded future move response.
        // Native replay still consumes that response at the actual event time.
        if (discard && h[H_PUBLIC_MOVE_INDEX] != h[H_PUBLIC_MOVE_COUNT]) {
            policy_fault(meta, 9007);
            return;
        }
        int target_mode = discard ? PMODE_ACTIVATION_COST_TARGET : PMODE_ACTIVATION_TARGET;
        int participant_mode = discard && !POLICY_PAID_ACTIVATION_HAS_MANA(profile)
                                   ? PMODE_ACTIVATION_DISCARD
                                   : PMODE_ACTIVATION_COST;
        if (selecting && !activation) {
            return;
        }
        int source = state[CP_SOURCE], selected = state[CP_SELECTED_REQUEST];
        bool target_priced = !participant && activation && profile &&
                             profile[ACTIVATION_TARGET_COUNTER_REDUCTION] > 0;
        if (selected < 0 || selected >= lease[AL_COUNT] || selected >= POLICY_OFFERS ||
            !policy_cast_window(h) ||
            meta[PM_MODE] != (participant     ? participant_mode
                                 : activation ? target_mode
                                              : PMODE_CAST_TARGET) ||
            source <= 0 || source >= slots ||
            objects[((long long)game * slots + source) * OBJECT_WORDS + F_INCARNATION] !=
                state[CP_SOURCE_INCARNATION] ||
            h[H_STEPS] != meta[PM_BOUNDARY_STEPS] || policy_cast_actor(h) != meta[PM_ACTOR] ||
            cast_requests[(game * POLICY_OFFERS + selected) * ANNOUNCEMENT_WORDS + ANN_SLOT] !=
                source ||
            !witnesses[(game * POLICY_OFFERS + selected) * 3] ||
            (activation &&
                (meta[PM_REQUEST] != state[CP_MENU_REQUEST] || state[CP_MENU_STEPS] != h[H_STEPS] ||
                    state[CP_ACTOR] != meta[PM_ACTOR] ||
                    state[CP_PROFILE] != bindings[selected * AB_WORDS + AB_PROFILE] ||
                    state[CP_DEFINITION] != bindings[selected * AB_WORDS + AB_DEFINITION] ||
                    state[CP_ABILITY] !=
                        cast_requests[(game * POLICY_OFFERS + selected) * ANNOUNCEMENT_WORDS +
                                      ANN_ABILITY] ||
                    !policy_announcement_binding(objects_game, activations, activation_count,
                        cast_requests + (game * POLICY_OFFERS + selected) * ANNOUNCEMENT_WORDS,
                        bindings + selected * AB_WORDS, meta[PM_ACTOR], slots)))) {
            policy_fault(meta, 9002);
            return;
        }
        if (participant && !policy_cast_participant_identity(objects_game, state,
                               all_participant_domain + game * slots * PD_COST_WORDS, tap_pair,
                               meta[PM_OFFER_COUNT] != 0, slots)) {
            policy_fault(meta, 9002);
            return;
        }
        if (discard && participant && profile[ACTIVATION_TARGET_FILTER]) {
            int target = state[CP_TARGET_SLOT];
            if (target <= 0 || target >= slots ||
                objects_game[target * OBJECT_WORDS + F_INCARNATION] !=
                    state[CP_TARGET_INCARNATION]) {
                policy_fault(meta, 9002);
                return;
            }
        }
        if (activation) {
            int row = game * POLICY_OFFERS + selected;
            for (int word = 0; word < 9; ++word) {
                if (all_bound_invoices[row * 9 + word] != invoices[row * 9 + word]) {
                    policy_fault(meta, 9002);
                    return;
                }
            }
        }
        int count = 0;
        int *target_domain = all_target_domain + game * (slots + PLAYER_COUNT) * PA_DOMAIN_WORDS;
        int *participant_domain = all_participant_domain + game * slots * PD_COST_WORDS;
        int candidates = participant ? slots : slots + PLAYER_COUNT + (activation ? 0 : QUEUE);
        if (!activation &&
            (slots > POLICY_PHYSICAL_SLOTS || h[H_STACK_COUNT] < 0 || h[H_STACK_COUNT] > QUEUE)) {
            policy_fault(meta, 9008);
            return;
        }
        for (int candidate = 0; candidate < candidates; ++candidate) {
            if (!activation && candidate >= slots + PLAYER_COUNT + h[H_STACK_COUNT]) {
                continue;
            }
            int target =
                candidate < slots ? candidate
                : candidate < slots + PLAYER_COUNT
                    ? TARGET_SELECTION_PLAYER0 - (candidate - slots)
                    : -3 - stack[(game * QUEUE + candidate - slots - PLAYER_COUNT) * FRAME_WORDS +
                                 FR_INSTANCE];
            int incarnation = target > 0 ? objects_game[target * OBJECT_WORDS + F_INCARNATION] : 0;
            int *entry = participant  ? participant_domain + candidate * PD_COST_WORDS
                         : activation ? target_domain + candidate * PA_DOMAIN_WORDS
                                      : nullptr;
            const int *result =
                participant ? (discard       ? discard_outcomes
                                  : tap_pair ? state[CP_TAP_FIRST_SLOT] ? tap_second_outcomes
                                                                        : tap_first_outcomes
                                             : participant_outcomes) +
                                  (game * slots + candidate) * 3
                : target_priced
                    ? target_funded_outcomes + (game * POLICY_CAST_TARGETS + candidate) * 3
                : discard
                    ? discard_target_outcomes + (game * (slots + PLAYER_COUNT) + candidate) * 3
                    : target_outcomes + (game * POLICY_CAST_TARGETS + candidate) * 3;
            int definition = target > 0 ? objects_game[target * OBJECT_WORDS + F_DEFINITION] : 0;
            if (target_priced) {
                const int *native =
                    target_native_outcomes + (game * POLICY_CAST_TARGETS + candidate) * 3;
                // Missing funding is coverage, not illegality; unknown native costs
                // remain explicit faults even when no paid witness can be made.
                if (!native[0] && native[1] && native[1] != ERR_COMMAND && native[1] != ERR_STALE) {
                    policy_fault(meta, 9008);
                    return;
                }
                int *bound =
                    target_bound_invoices + (game * (slots + PLAYER_COUNT) + candidate) * 9;
                const int *invoice = target_invoices + (game * POLICY_CAST_TARGETS + candidate) * 9;
                if (result[0]) {
                    for (int word = 0; word < 9; ++word) {
                        if (meta[PM_OFFER_COUNT] && bound[word] != invoice[word]) {
                            policy_fault(meta, 9002);
                            return;
                        }
                        bound[word] = invoice[word];
                    }
                }
            }
            if (activation && meta[PM_OFFER_COUNT] &&
                (entry[PA_DOMAIN_ACCEPTED] != result[0] ||
                    (entry[PA_DOMAIN_ACCEPTED] && entry[PA_DOMAIN_INCARNATION] != incarnation))) {
                policy_fault(meta, 9002);
                return;
            }
            if (activation) {
                entry[PA_DOMAIN_ACCEPTED] = result[0];
                entry[PA_DOMAIN_INCARNATION] = incarnation;
                if (participant) {
                    entry[PD_COST_DEFINITION] = definition;
                }
            }
            if (!result[0]) {
                if ((result[1] && result[1] != ERR_COMMAND && result[1] != ERR_STALE) ||
                    (!result[1] && result[2] != h[H_MODE])) {
                    policy_fault(meta, 9008);
                    return;
                }
                continue;
            }
            if (count == POLICY_OFFERS) {
                policy_fault(meta, 9008);
                return;
            }
            offers[count * 3] =
                participant ? participant_mode == PMODE_ACTIVATION_DISCARD ? PF_DISCARD : PF_SELECT
                : candidate ? PF_TARGET
                            : PF_DECLINE;
            offers[count * 3 + 1] = target;
            offers[count * 3 + 2] =
                target > 0
                    ? objects[((long long)game * slots + target) * OBJECT_WORDS + F_INCARNATION]
                    : 0;
            ++count;
        }
        if (!count) {
            policy_fault(meta, 9010);
            return;
        }
        meta[PM_OFFER_COUNT] = count;
        meta[PM_STATUS] = 1;
        return;
    }
    if (policy_cast_window(h) && policy_cast_root_mode(meta[PM_MODE])) {
        if (lease[AL_REQUEST] != meta[PM_REQUEST] || lease[AL_STEPS] != h[H_STEPS] ||
            lease[AL_ACTOR] != meta[PM_ACTOR]) {
            policy_fault(meta, 9002);
            return;
        }
        int count = meta[PM_OFFER_COUNT];
        for (int selected = 0; selected < lease[AL_COUNT]; ++selected) {
            int row = game * POLICY_OFFERS + selected;
            const int *request = cast_requests + row * ANNOUNCEMENT_WORDS;
            int *binding = bindings + selected * AB_WORDS;
            if (!request[ANN_KIND]) {
                continue;
            }
            if (!policy_announcement_binding(objects_game, activations, activation_count, request,
                    binding, meta[PM_ACTOR], slots)) {
                policy_fault(meta, 9002);
                return;
            }
            if (request[ANN_KIND] == ANN_KIND_ACTIVATE &&
                activations[binding[AB_PROFILE] * ACTIVATION_WORDS + ACTIVATION_SELECTED_DISCARD] &&
                h[H_PUBLIC_MOVE_INDEX] != h[H_PUBLIC_MOVE_COUNT]) {
                policy_fault(meta, 9007);
                return;
            }
            if (request[ANN_KIND] == ANN_KIND_ACTIVATE && !native_outcomes[row * 3] &&
                native_outcomes[row * 3 + 1] && native_outcomes[row * 3 + 1] != ERR_COMMAND &&
                native_outcomes[row * 3 + 1] != ERR_STALE) {
                policy_fault(meta, 9007);
                return;
            }
            if (request[ANN_KIND] == ANN_KIND_CAST && !native_outcomes[row * 3] &&
                ((native_outcomes[row * 3 + 1] && native_outcomes[row * 3 + 1] != ERR_COMMAND &&
                     native_outcomes[row * 3 + 1] != ERR_STALE) ||
                    (!native_outcomes[row * 3 + 1] && native_outcomes[row * 3 + 2] != h[H_MODE]))) {
                policy_fault(meta, 9008);
                return;
            }
            if (policy_resolution_cast_kind(h) &&
                ((!native_outcomes[row * 3] &&
                     ((native_outcomes[row * 3 + 1] &&
                          native_outcomes[row * 3 + 1] != ERR_COMMAND &&
                          native_outcomes[row * 3 + 1] != ERR_STALE) ||
                         (!native_outcomes[row * 3 + 1] &&
                             native_outcomes[row * 3 + 2] != h[H_MODE]))) ||
                    (!witnesses[row * 3] &&
                        ((witnesses[row * 3 + 1] && witnesses[row * 3 + 1] != ERR_COMMAND &&
                             witnesses[row * 3 + 1] != ERR_STALE) ||
                            (!witnesses[row * 3 + 1] && witnesses[row * 3 + 2] != h[H_MODE]))))) {
                policy_fault(meta, 9008);
                return;
            }
            int admitted = witnesses[row * 3];
            int *bound = all_bound_invoices + row * 9;
            if (lease[AL_PREPARED] && binding[AB_ADMITTED] != admitted) {
                policy_fault(meta, 9002);
                return;
            }
            for (int word = 0; word < 9; ++word) {
                if (lease[AL_PREPARED] && bound[word] != invoices[row * 9 + word]) {
                    policy_fault(meta, 9002);
                    return;
                }
                bound[word] = invoices[row * 9 + word];
            }
            binding[AB_ADMITTED] = admitted;
            if (!admitted || lease[AL_PREPARED]) {
                continue;
            }
            if (request[ANN_KIND] == ANN_KIND_CAST) {
                bool offered = false;
                for (int prior = 0; prior < selected; ++prior) {
                    const int *earlier =
                        cast_requests + (game * POLICY_OFFERS + prior) * ANNOUNCEMENT_WORDS;
                    offered |= earlier[ANN_KIND] == ANN_KIND_CAST &&
                               earlier[ANN_SLOT] == request[ANN_SLOT] &&
                               bindings[prior * AB_WORDS + AB_ADMITTED];
                }
                if (offered) {
                    continue;
                }
            }
            if (count == POLICY_OFFERS) {
                policy_fault(meta, 9008);
                return;
            }
            offers[count * 3] = request[ANN_KIND] == ANN_KIND_ACTIVATE ? PF_ACTIVATE : PF_CAST;
            offers[count * 3 + 1] = request[ANN_SLOT];
            offers[count * 3 + 2] = request[ANN_KIND] == ANN_KIND_CAST ? 0 : request[ANN_ABILITY];
            ++count;
        }
        if (!lease[AL_PREPARED]) {
            state[CP_FRAME] = state[CP_PAID] = state[CP_EXPECTED_FRAME] = 0;
            state[CP_SACRIFICE_SLOT] = state[CP_SACRIFICE_INCARNATION] = 0;
            state[CP_DISCARD_SLOT] = state[CP_DISCARD_INCARNATION] = 0;
            state[CP_TAP_FIRST_SLOT] = state[CP_TAP_FIRST_INCARNATION] =
                state[CP_TAP_FIRST_DEFINITION] = 0;
            state[CP_TARGET_SLOT] = state[CP_TARGET_INCARNATION] = 0;
            for (int color = 0; color < MANA_TYPE_COUNT; ++color) {
                state[CP_SPEND0 + color] = 0;
            }
            meta[PM_OFFER_COUNT] = count;
            lease[AL_PREPARED] = 1;
        }
        state[CP_DIRTY] = 0;
        state[CP_MENU_REQUEST] = meta[PM_REQUEST];
        state[CP_MENU_STEPS] = h[H_STEPS];
        return;
    }
    if (h[H_MODE] != M_ANNOUNCEMENT) {
        return;
    }
    if (!h[H_STACK_COUNT]) {
        policy_fault(meta, 9009);
        return;
    }
    const int *frame = stack + (game * QUEUE + h[H_STACK_COUNT] - 1) * FRAME_WORDS;
    if (!state[CP_EXPECTED_FRAME]) {
        // Existing explicit staged-spell imports remain supported. A paid
        // activation must originate in this constructor's witnessed root choice.
        if (!frame[FR_SPELL] || frame[FR_SOURCE] <= 0 || frame[FR_SOURCE] >= slots) {
            policy_fault(meta, 9009);
            return;
        }
        state[CP_EXPECTED_FRAME] = frame[FR_INSTANCE];
        state[CP_KIND] = ANN_KIND_CAST;
        state[CP_SELECTED_REQUEST] = -1;
        state[CP_SOURCE] = frame[FR_SOURCE];
        state[CP_SOURCE_INCARNATION] = frame[FR_INCARNATION];
        state[CP_DEFINITION] = objects_game[frame[FR_SOURCE] * OBJECT_WORDS + F_DEFINITION];
        state[CP_ABILITY] = frame[FR_ABILITY];
        state[CP_PROFILE] = -1;
        state[CP_ACTOR] = frame[FR_CONTROLLER];
    }
    int source = state[CP_SOURCE], actor = state[CP_ACTOR];
    bool activation = state[CP_KIND] == ANN_KIND_ACTIVATE;
    if (source <= 0 || source >= slots || actor != policy_cast_actor(h) ||
        actor != meta[PM_ACTOR] || frame[FR_INSTANCE] != state[CP_EXPECTED_FRAME] ||
        frame[FR_INSTANCE] != h[H_ANNOUNCEMENT_FRAME] || frame[FR_SOURCE] != source ||
        frame[FR_INCARNATION] != state[CP_SOURCE_INCARNATION] || frame[FR_CONTROLLER] != actor ||
        frame[FR_ABILITY] != state[CP_ABILITY] || bool(frame[FR_SPELL]) == activation ||
        objects_game[source * OBJECT_WORDS + F_INCARNATION] != state[CP_SOURCE_INCARNATION] ||
        objects_game[source * OBJECT_WORDS + F_DEFINITION] != state[CP_DEFINITION] ||
        (!activation && (objects_game[source * OBJECT_WORDS + F_ZONE] != Z_STACK ||
                            objects_game[source * OBJECT_WORDS + F_CONTROLLER] != actor))) {
        policy_fault(meta, 9002);
        return;
    }
    int selected = state[CP_SELECTED_REQUEST];
    if (selected >= 0) {
        if (selected >= lease[AL_COUNT] || selected >= POLICY_OFFERS) {
            policy_fault(meta, 9002);
            return;
        }
        const int *proposal =
            cast_requests + ((long long)game * POLICY_OFFERS + selected) * ANNOUNCEMENT_WORDS;
        const int *binding = bindings + selected * AB_WORDS;
        if (proposal[ANN_KIND] != state[CP_KIND] || proposal[ANN_SLOT] != source ||
            proposal[ANN_INCARNATION] + int(!activation) != state[CP_SOURCE_INCARNATION] ||
            proposal[ANN_ABILITY] != state[CP_ABILITY] ||
            binding[AB_DEFINITION] != state[CP_DEFINITION] ||
            binding[AB_PROFILE] != state[CP_PROFILE] || !binding[AB_ADMITTED]) {
            policy_fault(meta, 9002);
            return;
        }
    } else if (activation || selected != -1) {
        policy_fault(meta, 9002);
        return;
    }
    int unavailable = 0;
    if (activation) {
        int index = state[CP_PROFILE];
        if (index < 0 || index >= activation_count ||
            h[H_ANNOUNCEMENT_ACTIVATION_PROFILE] != index + 1) {
            policy_fault(meta, 9002);
            return;
        }
        const int *profile = activations + index * ACTIVATION_WORDS;
        if (!policy_paid_activation_profile(profile) ||
            profile[ACTIVATION_DEFINITION] != state[CP_DEFINITION] ||
            profile[ACTIVATION_ABILITY] != state[CP_ABILITY] ||
            profile[ACTIVATION_PROGRAM] != frame[FR_PROGRAM] ||
            objects_game[source * OBJECT_WORDS + F_ZONE] != profile[ACTIVATION_ZONE] ||
            (profile[ACTIVATION_ZONE] == Z_BATTLEFIELD
                    ? objects_game[source * OBJECT_WORDS + F_CONTROLLER]
                    : objects_game[source * OBJECT_WORDS + F_OWNER]) != actor) {
            policy_fault(meta, 9002);
            return;
        }
        if (profile[ACTIVATION_SELECTED_SACRIFICE_TYPES] ||
            profile[ACTIVATION_SELECTED_OTHER_GRAVEYARD_CREATURE_EXILE]) {
            int participant = state[CP_SACRIFICE_SLOT];
            if (participant <= 0 || participant >= slots ||
                h[H_ANNOUNCEMENT_SACRIFICE_SLOT] != participant ||
                h[H_ANNOUNCEMENT_SACRIFICE_INCARNATION] != state[CP_SACRIFICE_INCARNATION] ||
                objects_game[participant * OBJECT_WORDS + F_INCARNATION] !=
                    state[CP_SACRIFICE_INCARNATION] ||
                objects_game[participant * OBJECT_WORDS +
                             (profile[ACTIVATION_SELECTED_OTHER_GRAVEYARD_CREATURE_EXILE]
                                     ? F_OWNER
                                     : F_CONTROLLER)] != actor ||
                objects_game[participant * OBJECT_WORDS + F_DEFINITION] !=
                    all_participant_domain[(game * slots + participant) * PD_COST_WORDS +
                                           PD_COST_DEFINITION]) {
                policy_fault(meta, 9002);
                return;
            }
        }
        if (profile[ACTIVATION_SELECTED_DISCARD]) {
            int participant = state[CP_DISCARD_SLOT];
            if (participant <= 0 || participant >= slots ||
                h[H_ANNOUNCEMENT_DISCARD_SLOT] != participant ||
                h[H_ANNOUNCEMENT_DISCARD_INCARNATION] != state[CP_DISCARD_INCARNATION] ||
                objects_game[participant * OBJECT_WORDS + F_INCARNATION] !=
                    state[CP_DISCARD_INCARNATION] ||
                objects_game[participant * OBJECT_WORDS + F_OWNER] != actor ||
                objects_game[participant * OBJECT_WORDS + F_DEFINITION] !=
                    all_participant_domain[(game * slots + participant) * PD_COST_WORDS +
                                           PD_COST_DEFINITION]) {
                policy_fault(meta, 9002);
                return;
            }
        }
        unavailable = profile[ACTIVATION_TAP_COST] ? source : 0;
    } else if (h[H_ANNOUNCEMENT_ACTIVATION_PROFILE]) {
        policy_fault(meta, 9002);
        return;
    }
    if (!activation && state[CP_DISCARD_SLOT]) {
        int participant = state[CP_DISCARD_SLOT];
        if (participant <= 0 || participant >= slots ||
            h[H_ANNOUNCEMENT_DISCARD_SLOT] != participant ||
            h[H_ANNOUNCEMENT_DISCARD_INCARNATION] != state[CP_DISCARD_INCARNATION] ||
            objects_game[participant * OBJECT_WORDS + F_ZONE] != Z_HAND ||
            objects_game[participant * OBJECT_WORDS + F_OWNER] != actor ||
            objects_game[participant * OBJECT_WORDS + F_INCARNATION] !=
                state[CP_DISCARD_INCARNATION] ||
            objects_game[participant * OBJECT_WORDS + F_DEFINITION] !=
                all_participant_domain[(game * slots + participant) * PD_COST_WORDS +
                                       PD_COST_DEFINITION]) {
            policy_fault(meta, 9002);
            return;
        }
    }
    int invoice[9] = {h[H_ANNOUNCEMENT_GENERIC]};
    for (int color = 0; color < MANA_TYPE_COUNT; ++color) {
        invoice[1 + color] = h[H_ANNOUNCEMENT_WHITE + color];
    }
    invoice[7] = h[H_ANNOUNCEMENT_HYBRID_MASK];
    invoice[8] = h[H_ANNOUNCEMENT_HYBRID_COUNT];
    if (!policy_payable_invoice(h, invoice)) {
        policy_fault(meta, 9008);
        return;
    }
    bool first = state[CP_FRAME] != h[H_ANNOUNCEMENT_FRAME];
    for (int word = 0; word < 9; ++word) {
        if (!first && state[CP_INVOICE0 + word] != invoice[word]) {
            policy_fault(meta, 9002);
            return;
        }
        state[CP_INVOICE0 + word] = invoice[word];
    }
    if (first) {
        state[CP_FRAME] = h[H_ANNOUNCEMENT_FRAME];
        state[CP_PAID] = 0;
        state[CP_DIRTY] = 1;
        frozen = false;
        for (int color = 0; color < MANA_TYPE_COUNT; ++color) {
            state[CP_SPEND0 + color] = 0;
        }
        state[CP_COUNT] = policy_invoice_masks(invoice, state + CP_MASK0);
    }
    if (!state[CP_FRAME] || state[CP_COUNT] < 0) {
        policy_fault(meta, 9009);
        return;
    }
    // Native context/lot allocations, PAY/FLOAT roles and provenance are owned
    // by the cohesive mana constructor. Keep the exact leased frame/invoice
    // checks above, then let that consumer publish the actual payment menu.
    meta[PM_MODE] = activation ? (state[CP_SACRIFICE_SLOT] || state[CP_DISCARD_SLOT])
                                     ? PMODE_ACTIVATION_COST_PAYMENT
                                     : PMODE_ACTIVATING
                               : PMODE_CASTING;
    meta[PM_ACTOR] = actor;
}

__device__ void policy_bind_announcement(
    const int *h, const int *meta, const int *proposal, const int *binding, int *state) {
    state[CP_FRAME] = 0;
    state[CP_EXPECTED_FRAME] = h[H_NEXT_INSTANCE];
    state[CP_KIND] = proposal[ANN_KIND];
    state[CP_SOURCE] = proposal[ANN_SLOT];
    state[CP_SOURCE_INCARNATION] =
        proposal[ANN_INCARNATION] + int(proposal[ANN_KIND] == ANN_KIND_CAST);
    state[CP_DEFINITION] = binding[AB_DEFINITION];
    state[CP_ABILITY] = proposal[ANN_ABILITY];
    state[CP_PROFILE] = binding[AB_PROFILE];
    state[CP_ACTOR] = meta[PM_ACTOR];
    state[CP_SACRIFICE_SLOT] = proposal[ANN_SACRIFICE_SLOT];
    state[CP_SACRIFICE_INCARNATION] = proposal[ANN_SACRIFICE_INCARNATION];
    state[CP_DISCARD_SLOT] = proposal[ANN_DISCARD_SLOT];
    state[CP_DISCARD_INCARNATION] = proposal[ANN_DISCARD_INCARNATION];
    state[CP_TARGET_SLOT] = proposal[ANN_TARGET];
    state[CP_TARGET_INCARNATION] = proposal[ANN_TARGET_INCARNATION];
    state[CP_DIRTY] = 1;
}

__device__ void policy_cast_select(int *h, const int *objects, int *meta, const int *handle,
    int *cast_requests, const bool *targeted, const int *abilities, const int *activations,
    int activation_count, const int *bindings, const int *lease, const int *participant_domain,
    const int *spell_modes, int spell_mode_count, int *state, int *records, int *announcements,
    int *command, int slots) {
    int family = handle[2], source = handle[3];
    if ((family == PF_CAST || family == PF_ACTIVATE) && policy_cast_window(h)) {
        if (source <= 0 || source >= slots) {
            policy_fault(meta, 9002);
            return;
        }
        int selected = -1;
        if (lease[AL_COUNT] < 0 || lease[AL_COUNT] > POLICY_OFFERS) {
            policy_fault(meta, 9008);
            return;
        }
        for (int row = 0; row < lease[AL_COUNT]; ++row) {
            const int *candidate = cast_requests + row * ANNOUNCEMENT_WORDS;
            if (candidate[ANN_KIND] == (family == PF_CAST ? ANN_KIND_CAST : ANN_KIND_ACTIVATE) &&
                candidate[ANN_SLOT] == source && candidate[ANN_ABILITY] == handle[4] &&
                bindings[row * AB_WORDS + AB_ADMITTED]) {
                if (selected >= 0) {
                    policy_fault(meta, 9002);
                    return;
                }
                selected = row;
            }
        }
        if (selected < 0) {
            policy_fault(meta, 9002);
            return;
        }
        const int *proposal = cast_requests + selected * ANNOUNCEMENT_WORDS;
        const int *binding = bindings + selected * AB_WORDS;
        if ((family == PF_CAST) != (proposal[ANN_KIND] == ANN_KIND_CAST) ||
            proposal[ANN_SLOT] != source || proposal[ANN_ABILITY] != handle[4] ||
            !binding[AB_ADMITTED] || !lease[AL_PREPARED] || lease[AL_REQUEST] != meta[PM_REQUEST] ||
            lease[AL_STEPS] != h[H_STEPS] || lease[AL_ACTOR] != meta[PM_ACTOR] ||
            !policy_announcement_binding(
                objects, activations, activation_count, proposal, binding, meta[PM_ACTOR], slots)) {
            policy_fault(meta, 9002);
            return;
        }
        state[CP_SELECTED_REQUEST] = selected;
        const int *activation_profile = proposal[ANN_KIND] == ANN_KIND_ACTIVATE
                                            ? activations + binding[AB_PROFILE] * ACTIVATION_WORDS
                                            : nullptr;
        bool participant =
            activation_profile &&
            (activation_profile[ACTIVATION_SELECTED_SACRIFICE_TYPES] ||
                activation_profile[ACTIVATION_SELECTED_OTHER_GRAVEYARD_CREATURE_EXILE] ||
                activation_profile[ACTIVATION_SELECTED_DISCARD] ||
                activation_profile[ACTIVATION_SELECTED_TAP_COUNT]);
        bool discard =
            proposal[ANN_KIND] == ANN_KIND_ACTIVATE &&
            activations[binding[AB_PROFILE] * ACTIVATION_WORDS + ACTIVATION_SELECTED_DISCARD];
        if (targeted[selected] || participant) {
            state[CP_TARGETING] = targeted[selected] ? 1 : 2;
            if (proposal[ANN_KIND] == ANN_KIND_CAST) {
                state[CP_TARGET_ROLE] = state[CP_TARGET_FROZEN_ROLES] = 0;
                records[PCT_SELECTED_MODES] = records[PCT_CURSOR] = 0;
            } else {
                // The target projection reads the activation context words;
                // this path has no pair or variable-X context, so clear them
                // rather than leave an earlier decision's record behind.
                records[PA_CONTEXT_CHOSEN_X] = records[PA_CONTEXT_COMPONENT] = 0;
                records[PA_CONTEXT_PRIMARY] = records[PA_CONTEXT_SHAPE] = 0;
            }
            state[CP_TAP_FIRST_SLOT] = state[CP_TAP_FIRST_INCARNATION] =
                state[CP_TAP_FIRST_DEFINITION] = 0;
            state[CP_DISCARD_SLOT] = state[CP_DISCARD_INCARNATION] = 0;
            state[CP_TARGET_SLOT] = state[CP_TARGET_INCARNATION] = 0;
            state[CP_SOURCE] = source;
            state[CP_SOURCE_INCARNATION] = objects[source * OBJECT_WORDS + F_INCARNATION];
            state[CP_KIND] = proposal[ANN_KIND];
            state[CP_DEFINITION] = binding[AB_DEFINITION];
            state[CP_ABILITY] = proposal[ANN_ABILITY];
            state[CP_PROFILE] = binding[AB_PROFILE];
            state[CP_ACTOR] = meta[PM_ACTOR];
            const int *profile = proposal[ANN_KIND] == ANN_KIND_ACTIVATE
                                     ? activations + binding[AB_PROFILE] * ACTIVATION_WORDS
                                     : nullptr;
            meta[PM_MODE] =
                targeted[selected]
                    ? proposal[ANN_KIND] == ANN_KIND_ACTIVATE
                          ? discard ? PMODE_ACTIVATION_COST_TARGET : PMODE_ACTIVATION_TARGET
                          : PMODE_CAST_TARGET
                : discard && !POLICY_PAID_ACTIVATION_HAS_MANA(profile) ? PMODE_ACTIVATION_DISCARD
                                                                       : PMODE_ACTIVATION_COST;
            meta[PM_CURSOR] = source;
            meta[PM_STATUS] = 1;
            meta[PM_OFFER_COUNT] = 0;
            ++meta[PM_REQUEST];
            state[CP_MENU_REQUEST] = meta[PM_REQUEST];
            state[CP_MENU_STEPS] = h[H_STEPS];
            ++meta[PM_DECISION_ID];
            ++meta[PM_SEMANTIC_DECISIONS];
            return;
        }
        for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
            announcements[word] = proposal[word];
        }
        policy_bind_announcement(h, meta, proposal, binding, state);
        policy_cast_command(h, meta, command, CMD_BEGIN_ANNOUNCEMENT, meta[PM_ACTOR]);
    } else if (state[CP_TARGETING] == 2 && h[H_MODE] == M_PRIORITY &&
               (meta[PM_MODE] == PMODE_ACTIVATION_COST ||
                   meta[PM_MODE] == PMODE_ACTIVATION_DISCARD) &&
               (family == PF_SELECT || family == PF_DISCARD)) {
        int selected = state[CP_SELECTED_REQUEST];
        if (source <= 0 || source >= slots || selected < 0 || selected >= lease[AL_COUNT] ||
            selected >= POLICY_OFFERS || state[CP_KIND] != ANN_KIND_ACTIVATE ||
            state[CP_MENU_REQUEST] != meta[PM_REQUEST] || state[CP_MENU_STEPS] != h[H_STEPS] ||
            state[CP_ACTOR] != meta[PM_ACTOR] || policy_cast_actor(h) != meta[PM_ACTOR]) {
            policy_fault(meta, 9002);
            return;
        }
        const int *proposal = cast_requests + selected * ANNOUNCEMENT_WORDS;
        const int *binding = bindings + selected * AB_WORDS;
        const int *entry = participant_domain + source * PD_COST_WORDS;
        if (!entry[PD_COST_ACCEPTED] || entry[PD_COST_INCARNATION] != handle[4] ||
            objects[source * OBJECT_WORDS + F_INCARNATION] != handle[4] ||
            objects[source * OBJECT_WORDS + F_DEFINITION] != entry[PD_COST_DEFINITION] ||
            proposal[ANN_SLOT] != state[CP_SOURCE] ||
            proposal[ANN_INCARNATION] != state[CP_SOURCE_INCARNATION] ||
            proposal[ANN_ABILITY] != state[CP_ABILITY] ||
            binding[AB_DEFINITION] != state[CP_DEFINITION] ||
            binding[AB_PROFILE] != state[CP_PROFILE] || !binding[AB_ADMITTED] ||
            !policy_announcement_binding(
                objects, activations, activation_count, proposal, binding, meta[PM_ACTOR], slots)) {
            policy_fault(meta, 9002);
            return;
        }
        const int *profile = activations + binding[AB_PROFILE] * ACTIVATION_WORDS;
        bool discard = profile[ACTIVATION_SELECTED_DISCARD];
        if ((family == PF_DISCARD) != (discard && !POLICY_PAID_ACTIVATION_HAS_MANA(profile))) {
            policy_fault(meta, 9002);
            return;
        }
        if (profile[ACTIVATION_SELECTED_TAP_COUNT] && !state[CP_TAP_FIRST_SLOT]) {
            state[CP_TAP_FIRST_SLOT] = source;
            state[CP_TAP_FIRST_INCARNATION] = handle[4];
            state[CP_TAP_FIRST_DEFINITION] = objects[source * OBJECT_WORDS + F_DEFINITION];
            meta[PM_OFFER_COUNT] = 0;
            meta[PM_STATUS] = 1;
            ++meta[PM_REQUEST];
            state[CP_MENU_REQUEST] = meta[PM_REQUEST];
            state[CP_MENU_STEPS] = h[H_STEPS];
            ++meta[PM_DECISION_ID];
            ++meta[PM_SEMANTIC_DECISIONS];
            ++meta[PM_COMPONENTS];
            return;
        }
        for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
            announcements[word] = proposal[word];
        }
        if (profile[ACTIVATION_SELECTED_TAP_COUNT]) {
            announcements[ANN_TAP_FIRST_SLOT] = state[CP_TAP_FIRST_SLOT];
            announcements[ANN_TAP_FIRST_INCARNATION] = state[CP_TAP_FIRST_INCARNATION];
            announcements[ANN_TAP_SECOND_SLOT] = source;
            announcements[ANN_TAP_SECOND_INCARNATION] = handle[4];
        } else if (discard) {
            announcements[ANN_DISCARD_SLOT] = source;
            announcements[ANN_DISCARD_INCARNATION] = handle[4];
            if (profile[ACTIVATION_TARGET_FILTER]) {
                announcements[ANN_TARGET] = state[CP_TARGET_SLOT];
                announcements[ANN_TARGET_INCARNATION] = state[CP_TARGET_INCARNATION];
            }
        } else {
            announcements[ANN_SACRIFICE_SLOT] = source;
            announcements[ANN_SACRIFICE_INCARNATION] = handle[4];
        }
        state[CP_TARGETING] = 0;
        policy_bind_announcement(h, meta, announcements, binding, state);
        policy_cast_command(h, meta, command,
            POLICY_PAID_ACTIVATION_HAS_MANA(profile) ? CMD_BEGIN_ANNOUNCEMENT : CMD_ANNOUNCE,
            meta[PM_ACTOR]);
        ++meta[PM_COMPONENTS];
    } else if (state[CP_TARGETING] == 1 && policy_cast_window(h) &&
               (meta[PM_MODE] == PMODE_CAST_TARGET || meta[PM_MODE] == PMODE_ACTIVATION_TARGET ||
                   meta[PM_MODE] == PMODE_ACTIVATION_COST_TARGET) &&
               (family == PF_TARGET || family == PF_DECLINE)) {
        int slot = state[CP_SOURCE];
        if (slot <= 0 || slot >= slots ||
            objects[slot * OBJECT_WORDS + F_INCARNATION] != state[CP_SOURCE_INCARNATION] ||
            (source > 0 &&
                (source >= slots || objects[source * OBJECT_WORDS + F_INCARNATION] != handle[4]))) {
            policy_fault(meta, 9002);
            return;
        }
        int selected = state[CP_SELECTED_REQUEST];
        if (selected < 0 || selected >= lease[AL_COUNT] || selected >= POLICY_OFFERS) {
            policy_fault(meta, 9002);
            return;
        }
        const int *proposal = cast_requests + selected * ANNOUNCEMENT_WORDS;
        const int *binding = bindings + selected * AB_WORDS;
        if (proposal[ANN_SLOT] != slot || proposal[ANN_KIND] != state[CP_KIND] ||
            proposal[ANN_ABILITY] != state[CP_ABILITY] ||
            binding[AB_PROFILE] != state[CP_PROFILE] ||
            binding[AB_DEFINITION] != state[CP_DEFINITION] ||
            !policy_announcement_binding(
                objects, activations, activation_count, proposal, binding, meta[PM_ACTOR], slots)) {
            policy_fault(meta, 9002);
            return;
        }
        if (proposal[ANN_KIND] == ANN_KIND_ACTIVATE &&
            activations[binding[AB_PROFILE] * ACTIVATION_WORDS + ACTIVATION_SELECTED_DISCARD]) {
            state[CP_TARGET_SLOT] = source;
            state[CP_TARGET_INCARNATION] = handle[4];
            state[CP_TARGETING] = 2;
            meta[PM_MODE] = PMODE_ACTIVATION_COST;
            meta[PM_CURSOR] = state[CP_SOURCE];
            meta[PM_STATUS] = 1;
            meta[PM_OFFER_COUNT] = 0;
            ++meta[PM_REQUEST];
            state[CP_MENU_REQUEST] = meta[PM_REQUEST];
            state[CP_MENU_STEPS] = h[H_STEPS];
            ++meta[PM_DECISION_ID];
            ++meta[PM_SEMANTIC_DECISIONS];
            ++meta[PM_COMPONENTS];
            return;
        }
        int *selected_proposal = cast_requests + selected * ANNOUNCEMENT_WORDS;
        if (proposal[ANN_KIND] == ANN_KIND_CAST) {
            int role = state[CP_TARGET_ROLE], frozen = state[CP_TARGET_FROZEN_ROLES];
            if (role < 0 || role >= TARGET_ROLES || frozen < 0 || frozen >= 32 ||
                (frozen & (1 << role))) {
                policy_fault(meta, 9002);
                return;
            }
            selected_proposal[policy_announcement_target_word(role, false)] =
                family == PF_DECLINE ? 0 : source;
            selected_proposal[policy_announcement_target_word(role, true)] = handle[4];
            state[CP_TARGET_FROZEN_ROLES] = frozen | (1 << role);
            int declaration = spell_target_declaration_index(
                spell_modes, spell_mode_count, state[CP_DEFINITION], state[CP_ABILITY]);
            int next = role + 1;
            while (declaration >= 0 && next < TARGET_ROLES &&
                   !spell_declaration_target_filter(
                       spell_modes + declaration * SPELL_MODE_WORDS, next)) {
                ++next;
            }
            if (declaration < 0) {
                next = TARGET_ROLES;
            }
            if (next < TARGET_ROLES) {
                state[CP_TARGET_ROLE] = next;
                if (state[CP_DEFINITION] == 106570) {
                    int mask = records[PCT_SELECTED_MODES];
                    int child = -1;
                    for (int index = 0, remaining = next; index < 5; ++index) {
                        if ((mask & (1 << index)) && remaining-- == 0) {
                            child = index;
                            break;
                        }
                    }
                    records[PCT_CURSOR] = child + 1;
                }
                state[CP_DIRTY] = 1;
                meta[PM_OFFER_COUNT] = 0;
                state[CP_MENU_REQUEST] = ++meta[PM_REQUEST];
                state[CP_MENU_STEPS] = h[H_STEPS];
                ++meta[PM_DECISION_ID];
                ++meta[PM_SEMANTIC_DECISIONS];
                ++meta[PM_COMPONENTS];
                return;
            }
        }
        for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
            announcements[word] = selected_proposal[word];
        }
        if (proposal[ANN_KIND] != ANN_KIND_CAST) {
            announcements[ANN_TARGET] = family == PF_DECLINE ? 0 : source;
            announcements[ANN_TARGET_INCARNATION] = handle[4];
        }
        state[CP_TARGETING] = 0;
        policy_bind_announcement(h, meta, proposal, binding, state);
        policy_cast_command(h, meta, command, CMD_BEGIN_ANNOUNCEMENT, meta[PM_ACTOR]);
        ++meta[PM_COMPONENTS];
    } else if (family == PF_PAY && h[H_MODE] == M_ANNOUNCEMENT) {
        int unit = handle[4] / 8, color = handle[4] % 8 - 1;
        if (unit < 0 || unit >= state[CP_COUNT] || color < 0 || color >= MANA_TYPE_COUNT ||
            (state[CP_PAID] & (1u << unit))) {
            policy_fault(meta, 9001);
            return;
        }
        state[CP_PAID] |= 1u << unit;
        ++state[CP_SPEND0 + color];
        state[CP_DIRTY] = 1;
        if (source > 0) {
            for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
                announcements[word] = 0;
            }
            announcements[ANN_KIND] = ANN_KIND_ACTIVATE;
            announcements[ANN_SLOT] = source;
            announcements[ANN_INCARNATION] = objects[source * OBJECT_WORDS + F_INCARNATION];
            announcements[ANN_ABILITY] = abilities[source * MANA_TYPE_COUNT + color];
            announcements[ANN_MANA_CHOICE] = color;
            policy_cast_command(h, meta, command, CMD_ANNOUNCE, meta[PM_ACTOR]);
        } else {
            meta[PM_STATUS] = 1; // Constructor-only reservation: freeze native advancement.
        }
    } else {
        policy_fault(meta, 9001);
        return;
    }
    ++meta[PM_REQUEST];
    ++meta[PM_SEMANTIC_DECISIONS];
}
