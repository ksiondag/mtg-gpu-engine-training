// Shared policy request lifetime, validation and component dispatch.
__device__ void policy_fault(int *meta, int error) {
    meta[PM_STATUS] = 3;
    meta[PM_ERROR] = error;
    meta[PM_OFFER_COUNT] = 0;
}

extern "C" __global__ void policy_frontier(int *headers, const int *all_objects, int *all_meta,
    int *all_offers, int *all_commands, int games, int slots) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    int *header = headers + game * HEADER_WORDS;
    int *meta = all_meta + game * PM_WORDS;
    if (meta[PM_ERROR]) {
        return;
    }
    if (header[H_COMMAND] != header[H_COMMAND_COUNT]) {
        meta[PM_STATUS] = 0;
        return;
    }
    // Only an outstanding target decision owns the old priority boundary.
    // A consumed choice may already have entered native staged payment.
    if (policy_announcement_choice_mode(meta[PM_MODE]) && meta[PM_MODE] != PMODE_CAST_TARGET &&
        meta[PM_STATUS] == 1 &&
        (!policy_cast_window(header) || header[H_STEPS] != meta[PM_BOUNDARY_STEPS] ||
            header[H_TURN] != meta[PM_TURN] || header[H_TURN_STEP] != meta[PM_STEP] ||
            policy_cast_actor(header) != meta[PM_ACTOR])) {
        policy_fault(meta, 9002);
        return;
    }
    bool attack = header[H_MODE] == M_TURN_ACTION && header[H_TURN_STEP] == STEP_DECLARE_ATTACKERS;
    bool block = header[H_MODE] == M_TURN_ACTION && header[H_TURN_STEP] == STEP_DECLARE_BLOCKERS;
    if (meta[PM_KIND] == POLICY_PAYMENT_KIND) {
        if (!policy_payment_window(header) || header[H_STEPS] != meta[PM_BOUNDARY_STEPS]) {
            policy_fault(meta, 9002);
        }
        return;
    }
    if (meta[PM_KIND] == POLICY_DAMAGE_KIND) {
        if (header[H_MODE] != M_DAMAGE_ASSIGNMENT || header[H_STEPS] != meta[PM_BOUNDARY_STEPS]) {
            policy_fault(meta, 9002);
        }
        return;
    }
    if (meta[PM_KIND] == POLICY_LOOK_KIND) {
        if (header[H_MODE] != M_LOOK_CHOICE || header[H_STEPS] != meta[PM_BOUNDARY_STEPS]) {
            policy_fault(meta, 9002);
        }
        return;
    }
    if (meta[PM_KIND]) {
        if ((!attack && !block) || header[H_TURN] != meta[PM_TURN] ||
            header[H_STEPS] != meta[PM_BOUNDARY_STEPS] || header[H_TURN_STEP] != meta[PM_STEP]) {
            policy_fault(meta, 9002);
        } else {
            meta[PM_STATUS] = 1;
        }
        return;
    }
    if (meta[PM_STATUS] == 1 && header[H_STEPS] == meta[PM_BOUNDARY_STEPS] &&
        ((header[H_MODE] == M_OPENING && meta[PM_MODE] == PMODE_OPENING) ||
            (header[H_MODE] == M_TURN_ACTION && header[H_TURN_STEP] == STEP_CLEANUP &&
                meta[PM_MODE] == PMODE_DISCARD) ||
            (header[H_MODE] == M_DAMAGE_ASSIGNMENT && meta[PM_MODE] == PMODE_DAMAGE) ||
            (header[H_MODE] == M_OBJECT_CHOICE &&
                (policy_resolution_cast_root_mode(meta[PM_MODE]) ||
                    (policy_resolution_cast_kind(header) &&
                        policy_announcement_choice_mode(meta[PM_MODE])) ||
                    policy_discard_mode(meta[PM_MODE]) || policy_entry_choice_mode(meta[PM_MODE]) ||
                    meta[PM_MODE] == PMODE_COLOR || meta[PM_MODE] == PMODE_LEGEND_KEEP ||
                    policy_resolution_mode(meta[PM_MODE]) || policy_scalar_mode(meta[PM_MODE]) ||
                    policy_outside_mode(meta[PM_MODE]) || meta[PM_MODE] == PMODE_PROLIFERATE ||
                    meta[PM_MODE] == PMODE_CHOOSE_TYPE)) ||
            (header[H_MODE] == M_TARGET && meta[PM_MODE] == PMODE_TRIGGER_TARGET) ||
            (header[H_MODE] == M_ORDER && meta[PM_MODE] == PMODE_TRIGGER_ORDER) ||
            (header[H_MODE] == M_TRIGGER_MODE && meta[PM_MODE] == PMODE_TRIGGER_MODE) ||
            (header[H_MODE] == M_ANNOUNCEMENT &&
                (meta[PM_MODE] == PMODE_CASTING || meta[PM_MODE] == PMODE_ACTIVATING ||
                    meta[PM_MODE] == PMODE_ACTIVATION_COST_PAYMENT)) ||
            (header[H_MODE] == M_PRIORITY &&
                (meta[PM_MODE] == PMODE_PRIORITY ||
                    policy_announcement_choice_mode(meta[PM_MODE])) &&
                meta[PM_ACTOR] == header[H_PRIORITY]))) {
        return;
    }
    int actor = policy_cast_actor(header);
    meta[PM_ACTOR] = actor >= 0 && actor < PLAYER_COUNT ? actor : 0;
    meta[PM_MODE] = 0;
    meta[PM_STATUS] = header[H_MODE] == M_FINISHED ? 2 : header[H_ERROR] ? 3 : 0;
    meta[PM_OFFER_COUNT] = 0;
    if (header[H_MODE] == M_OPENING) {
        policy_opening_prepare(header, all_objects + (long long)game * slots * OBJECT_WORDS, meta,
            all_offers + game * 256 * 3, all_commands + game * COMMANDS * COMMAND_WORDS, slots);
        return;
    }
    if (header[H_MODE] == M_TURN_ACTION && header[H_TURN_STEP] == STEP_CLEANUP) {
        meta[PM_ACTOR] = header[H_ACTIVE];
        meta[PM_MODE] = PMODE_DISCARD;
        meta[PM_CURSOR] = 0;
        meta[PM_COUNT] = -1;
        meta[PM_STATUS] = 1;
        meta[PM_TURN] = header[H_TURN];
        meta[PM_STEP] = header[H_TURN_STEP];
        meta[PM_BOUNDARY_STEPS] = header[H_STEPS];
        ++meta[PM_REQUEST];
        ++meta[PM_DECISION_ID];
        return;
    }
    if (attack || block) {
        if (header[H_ACTIVE] < 0 || header[H_ACTIVE] >= 2) {
            policy_fault(meta, 9004);
            return;
        }
        meta[PM_KIND] = attack ? 1 : 2;
        meta[PM_ACTOR] = attack ? header[H_ACTIVE] : 1 - header[H_ACTIVE];
        meta[PM_MODE] = attack ? 5 : 6;
        meta[PM_CURSOR] = 0;
        meta[PM_COUNT] = -1;
        meta[PM_STATUS] = 1;
        meta[PM_TURN] = header[H_TURN];
        meta[PM_STEP] = header[H_TURN_STEP];
        meta[PM_BOUNDARY_STEPS] = header[H_STEPS];
        ++meta[PM_DECISION_ID];
        ++meta[PM_REQUEST];
    }
}

extern "C" __global__ void policy_select(int *all_headers, const int *all_objects,
    const int *all_turn_objects, int *all_meta, int *all_records, int *all_declarations,
    int *all_selections, int selection_capacity, int *all_commands, int *all_offers,
    const int *handles, const bool *offered, const long long *selected, const bool *active,
    const int *priority_requests, int *activation_requests, const int *activation_sources,
    int *activation_lease, const int *activation_domain, const int *activations,
    int activation_count, int *all_announcements, int announcement_capacity, int *cast_requests,
    const bool *targeted_casts, const int *source_abilities, const int *cast_bindings,
    const int *cast_lease, int *cast_states, const int *participant_domain,
    const int *spell_x_funded, const int *spell_cost_funded,
    const PolicyDamageInfo *all_damage_info, const bool *all_damage_legal, const int *all_events,
    const int *all_stack, const int *all_target_options, const int *all_pending,
    const bool *all_order_eligible, const signed char *all_mode_eligible, const int *spell_modes,
    int spell_mode_count, const int *all_look_state, const int *all_look_outcomes,
    const int *all_scalar_domain, const int *all_type_domain, const int *all_entry_domain,
    int *mana_control, int *mana_chunks, int *mana_reservations, const int *mana_domain,
    const int *mana_sources, int mana_source_capacity, int games, int slots) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games || !active[game]) {
        return;
    }
    int *header = all_headers + game * HEADER_WORDS;
    int *meta = all_meta + game * PM_WORDS;
    int *records = all_records + game * POLICY_RECORD_WORDS;
    const int *objects = all_objects + (long long)game * slots * OBJECT_WORDS;
    // A refreshed native domain may have already rejected this request.
    // Keep that diagnostic and leave the world untouched.
    if (meta[PM_ERROR]) {
        return;
    }
    long long index = selected[game];
    if (index < 0 || index >= 256 || meta[PM_STATUS] != 1 || !offered[game * 256 + index]) {
        policy_fault(meta, 9001);
        return;
    }
    const int *handle = handles + (game * 256 + index) * 5;
    if (handle[0] != meta[PM_REQUEST] || handle[1] != meta[PM_ACTOR] ||
        header[H_STEPS] != meta[PM_BOUNDARY_STEPS] || header[H_TURN] != meta[PM_TURN] ||
        header[H_TURN_STEP] != meta[PM_STEP] || header[H_COMMAND] != header[H_COMMAND_COUNT]) {
        policy_fault(meta, 9002);
        return;
    }
    bool current = false;
    const int *offers = all_offers + game * 256 * 3;
    for (int candidate = 0; candidate < meta[PM_OFFER_COUNT]; ++candidate) {
        const int *offer = offers + candidate * 3;
        current |= offer[0] == handle[2] && offer[1] == handle[3] && offer[2] == handle[4];
    }
    if (!current) {
        policy_fault(meta, 9001);
        return;
    }
    if (policy_mana_select(header, objects, meta, handle, int(index), cast_states + game * CP_WORDS,
            mana_control + game * MC_WORDS, mana_chunks + game * POLICY_MANA_CHUNKS * MK_WORDS,
            mana_reservations + game * POLICY_COST_UNITS * MR_WORDS,
            mana_domain + game * POLICY_OFFERS * MD_WORDS,
            all_announcements + game * announcement_capacity * ANNOUNCEMENT_WORDS,
            all_commands + game * COMMANDS * COMMAND_WORDS,
            mana_sources + (long long)game * mana_source_capacity * ANNOUNCEMENT_WORDS,
            mana_source_capacity, slots)) {
        return;
    }
    if (header[H_MODE] == M_LOOK_CHOICE && meta[PM_KIND] == POLICY_LOOK_KIND) {
        policy_surveil_select(header, objects, all_look_state + game * LOOK_STATE_WORDS,
            all_stack + game * QUEUE * FRAME_WORDS,
            all_look_outcomes + game * POLICY_LOOK_VARIANTS * 3, meta, records, handle,
            all_commands + game * COMMANDS * COMMAND_WORDS, slots);
        return;
    }
    if (header[H_MODE] == M_OBJECT_CHOICE && policy_discard_mode(meta[PM_MODE])) {
        policy_effect_discard_select(header, objects, all_stack + game * QUEUE * FRAME_WORDS,
            all_target_options + game * slots, all_scalar_domain + game * SQ_WORDS, meta, records,
            handle, all_commands + game * COMMANDS * COMMAND_WORDS, slots);
        return;
    }
    if (header[H_MODE] == M_OBJECT_CHOICE &&
        (meta[PM_MODE] == PMODE_COLOR || meta[PM_MODE] == PMODE_LEGEND_KEEP)) {
        policy_entry_legend_select(header, objects, all_stack + game * QUEUE * FRAME_WORDS,
            all_target_options + game * slots, meta, records, handle,
            all_commands + game * COMMANDS * COMMAND_WORDS, slots);
        return;
    }
    if (header[H_MODE] == M_OBJECT_CHOICE && policy_entry_choice_mode(meta[PM_MODE])) {
        policy_entry_choice_select(header, objects,
            all_turn_objects + (long long)game * slots * TURN_OBJECT_WORDS,
            all_stack + game * QUEUE * FRAME_WORDS, all_target_options + game * slots,
            all_entry_domain + game * (EB_WORDS + slots * EW_WORDS), meta, records, handle,
            all_announcements + game * announcement_capacity * ANNOUNCEMENT_WORDS,
            announcement_capacity, all_commands + game * COMMANDS * COMMAND_WORDS, slots);
        return;
    }
    if (header[H_MODE] == M_OBJECT_CHOICE && policy_resolution_mode(meta[PM_MODE])) {
        policy_resolution_select(header, objects, all_stack + game * QUEUE * FRAME_WORDS,
            all_target_options + game * slots, meta, records, handle,
            all_commands + game * COMMANDS * COMMAND_WORDS, slots);
        return;
    }
    if (header[H_MODE] == M_OBJECT_CHOICE && meta[PM_MODE] == PMODE_CHOOSE_TYPE) {
        policy_creature_type_select(header, all_stack + game * QUEUE * FRAME_WORDS,
            all_type_domain + (long long)game * TYPE_QUERY_WORDS, meta, records, handle,
            all_commands + game * COMMANDS * COMMAND_WORDS, all_offers + game * POLICY_OFFERS * 3);
        return;
    }
    if (header[H_MODE] == M_OBJECT_CHOICE && meta[PM_MODE] == PMODE_PROLIFERATE) {
        policy_proliferate_select(header, objects, all_stack + game * QUEUE * FRAME_WORDS,
            all_target_options + game * slots, all_scalar_domain + game * SQ_WORDS, meta, records,
            handle, all_commands + game * COMMANDS * COMMAND_WORDS, slots);
        return;
    }
    if (header[H_MODE] == M_OBJECT_CHOICE && policy_outside_mode(meta[PM_MODE])) {
        policy_outside_select(header, objects, all_stack + game * QUEUE * FRAME_WORDS,
            all_target_options + game * slots, all_scalar_domain + game * SQ_WORDS, meta, records,
            handle, all_commands + game * COMMANDS * COMMAND_WORDS, slots);
        return;
    }
    if (header[H_MODE] == M_OBJECT_CHOICE && policy_scalar_mode(meta[PM_MODE])) {
        policy_scalar_select(header, objects, all_stack + game * QUEUE * FRAME_WORDS,
            all_scalar_domain + game * SQ_WORDS, meta, records, handle,
            all_commands + game * COMMANDS * COMMAND_WORDS, all_offers + game * POLICY_OFFERS * 3,
            slots);
        return;
    }
    if (header[H_MODE] == M_OPENING && meta[PM_MODE] == PMODE_OPENING) {
        policy_opening_select(
            header, objects, meta, handle, all_commands + game * COMMANDS * COMMAND_WORDS);
        return;
    }
    if (policy_resolution_cast_kind(header)) {
        if (!policy_resolution_cast_identity(
                header, objects, all_stack + game * QUEUE * FRAME_WORDS, records, slots)) {
            policy_fault(meta, 9002);
            return;
        }
        if (policy_resolution_cast_decline(header, objects, all_stack + game * QUEUE * FRAME_WORDS,
                meta, records, handle, all_commands + game * COMMANDS * COMMAND_WORDS, slots)) {
            return;
        }
    }
    if (policy_cast_window(header) &&
        (meta[PM_MODE] == PMODE_CAST_MODE ||
            (policy_cast_root_mode(meta[PM_MODE]) && handle[2] == PF_CAST)) &&
        policy_spell_mode_select(header, objects, meta, handle, spell_modes, spell_mode_count,
            cast_requests + (long long)game * POLICY_OFFERS * ANNOUNCEMENT_WORDS,
            cast_bindings + game * POLICY_OFFERS * AB_WORDS, cast_lease + game * AL_WORDS,
            cast_states + game * CP_WORDS, records,
            all_announcements + game * announcement_capacity * ANNOUNCEMENT_WORDS,
            all_commands + game * COMMANDS * COMMAND_WORDS, slots)) {
        return;
    }
    if (policy_cast_window(header) &&
        (meta[PM_MODE] == PMODE_SPELL_COST || meta[PM_MODE] == PMODE_HYBRID_CHOOSE ||
            (policy_cast_root_mode(meta[PM_MODE]) && handle[2] == PF_CAST)) &&
        policy_spell_cost_options_select(header, objects, meta, handle,
            cast_requests + (long long)game * POLICY_OFFERS * ANNOUNCEMENT_WORDS,
            targeted_casts + game * POLICY_OFFERS, cast_bindings + game * POLICY_OFFERS * AB_WORDS,
            cast_lease + game * AL_WORDS,
            spell_cost_funded + (long long)game * (POLICY_OFFERS + 1) * 3,
            cast_states + game * CP_WORDS, records,
            all_announcements + game * announcement_capacity * ANNOUNCEMENT_WORDS,
            all_commands + game * COMMANDS * COMMAND_WORDS, slots)) {
        return;
    }
    if (policy_cast_window(header) &&
        policy_spell_cost_select(header, objects, meta, handle,
            cast_requests + (long long)game * POLICY_OFFERS * ANNOUNCEMENT_WORDS,
            cast_bindings + game * POLICY_OFFERS * AB_WORDS, cast_lease + game * AL_WORDS,
            participant_domain + game * slots * PD_COST_WORDS, cast_states + game * CP_WORDS,
            records, all_announcements + game * announcement_capacity * ANNOUNCEMENT_WORDS,
            all_commands + game * COMMANDS * COMMAND_WORDS, slots)) {
        return;
    }
    if (policy_cast_window(header) &&
        (meta[PM_MODE] == PMODE_CAST_X ||
            (policy_cast_root_mode(meta[PM_MODE]) && handle[2] == PF_CAST)) &&
        policy_spell_x_select(header, objects, meta, handle,
            cast_requests + (long long)game * POLICY_OFFERS * ANNOUNCEMENT_WORDS,
            targeted_casts + game * POLICY_OFFERS, cast_bindings + game * POLICY_OFFERS * AB_WORDS,
            cast_lease + game * AL_WORDS,
            spell_x_funded + (long long)game * (POLICY_OFFERS + 1) * 3,
            cast_states + game * CP_WORDS,
            all_announcements + game * announcement_capacity * ANNOUNCEMENT_WORDS,
            all_commands + game * COMMANDS * COMMAND_WORDS, slots)) {
        return;
    }
    bool paid_activation = false;
    const int *proposal_lease = cast_lease + game * AL_WORDS;
    if (handle[2] == PF_ACTIVATE && handle[3] > 0 && handle[3] < slots &&
        proposal_lease[AL_COUNT] >= 0 && proposal_lease[AL_COUNT] <= POLICY_OFFERS) {
        for (int row = 0; row < proposal_lease[AL_COUNT]; ++row) {
            const int *proposal =
                cast_requests + ((long long)game * POLICY_OFFERS + row) * ANNOUNCEMENT_WORDS;
            paid_activation |= proposal[ANN_KIND] == ANN_KIND_ACTIVATE &&
                               proposal[ANN_SLOT] == handle[3] &&
                               proposal[ANN_ABILITY] == handle[4];
        }
    }
    if ((policy_cast_window(header) && policy_cast_root_mode(meta[PM_MODE]) &&
            (handle[2] == PF_CAST || paid_activation)) ||
        (policy_cast_window(header) && policy_announcement_choice_mode(meta[PM_MODE]) &&
            (meta[PM_MODE] == PMODE_CAST_TARGET || cast_states[game * CP_WORDS + CP_TARGETING])) ||
        (header[H_MODE] == M_ANNOUNCEMENT &&
            (meta[PM_MODE] == PMODE_CASTING || meta[PM_MODE] == PMODE_ACTIVATING ||
                meta[PM_MODE] == PMODE_ACTIVATION_COST_PAYMENT))) {
        policy_cast_select(header, objects, meta, handle,
            cast_requests + (long long)game * POLICY_OFFERS * ANNOUNCEMENT_WORDS,
            targeted_casts + game * POLICY_OFFERS, source_abilities + game * slots * 6, activations,
            activation_count, cast_bindings + game * POLICY_OFFERS * AB_WORDS,
            cast_lease + game * AL_WORDS, participant_domain + game * slots * PD_COST_WORDS,
            spell_modes, spell_mode_count, cast_states + game * CP_WORDS, records,
            all_announcements + game * announcement_capacity * ANNOUNCEMENT_WORDS,
            all_commands + game * COMMANDS * COMMAND_WORDS, slots);
        return;
    }
    if (header[H_MODE] == M_PRIORITY &&
        ((meta[PM_MODE] == PMODE_PRIORITY && handle[2] == PF_ACTIVATE) ||
            (meta[PM_MODE] == PMODE_ACTIVATION_TARGET || meta[PM_MODE] == PMODE_LOYALTY_X))) {
        policy_activation_select(header, objects, activations, activation_count, meta, handle,
            activation_requests + (long long)game * POLICY_OFFERS * ANNOUNCEMENT_WORDS,
            activation_sources + game * POLICY_OFFERS * PA_SOURCE_WORDS, records,
            activation_lease + game * PA_LEASE_WORDS,
            activation_domain + game * PA_DOMAIN_ROWS(slots) * PA_DOMAIN_WORDS,
            all_announcements + game * announcement_capacity * ANNOUNCEMENT_WORDS,
            all_commands + game * COMMANDS * COMMAND_WORDS, slots);
        return;
    }
    if (header[H_MODE] == M_PRIORITY && meta[PM_MODE] == PMODE_PRIORITY) {
        policy_priority_select(header, meta, handle,
            priority_requests + (long long)game * slots * ANNOUNCEMENT_WORDS,
            all_announcements + game * announcement_capacity * ANNOUNCEMENT_WORDS,
            all_commands + game * COMMANDS * COMMAND_WORDS, slots);
        return;
    }
    if (header[H_MODE] == M_DAMAGE_ASSIGNMENT && meta[PM_MODE] == PMODE_DAMAGE) {
        policy_damage_select(header, objects, meta, all_damage_info[game],
            all_damage_legal + game * 256, all_events + game * EVENTS * EVENT_WORDS, records,
            all_declarations + game * DECLARATIONS * DECLARATION_WORDS,
            all_commands + game * COMMANDS * COMMAND_WORDS, handle, slots);
        return;
    }
    if (header[H_MODE] == M_TRIGGER_MODE && meta[PM_MODE] == PMODE_TRIGGER_MODE) {
        policy_mode_select(header, all_stack + game * QUEUE * FRAME_WORDS,
            all_mode_eligible + game * spell_mode_count, spell_modes, spell_mode_count, meta,
            records, handle, all_commands + game * COMMANDS * COMMAND_WORDS);
        return;
    }
    if (header[H_MODE] == M_TARGET && meta[PM_MODE] == PMODE_TRIGGER_TARGET) {
        policy_target_select(header, objects, all_stack + game * QUEUE * FRAME_WORDS,
            all_target_options + game * slots, meta, records, handle,
            all_commands + game * COMMANDS * COMMAND_WORDS, slots);
        return;
    }
    if (header[H_MODE] == M_ORDER && meta[PM_MODE] == PMODE_TRIGGER_ORDER) {
        policy_order_select(header, all_pending + game * QUEUE * FRAME_WORDS,
            all_order_eligible + game * QUEUE, meta, handle,
            all_commands + game * COMMANDS * COMMAND_WORDS);
        return;
    }
    if (header[H_MODE] != M_TURN_ACTION) {
        policy_fault(meta, 9002);
        return;
    }
    if (header[H_TURN_STEP] == STEP_CLEANUP && meta[PM_MODE] == PMODE_DISCARD) {
        policy_cleanup_select(header, objects, meta, records,
            all_selections + game * selection_capacity * SELECTION_WORDS, selection_capacity,
            all_commands + game * COMMANDS * COMMAND_WORDS, handle, slots);
        return;
    }
    policy_combat_select(header, objects, meta, records,
        all_declarations + game * DECLARATIONS * DECLARATION_WORDS,
        all_commands + game * COMMANDS * COMMAND_WORDS, handle, slots);
}
