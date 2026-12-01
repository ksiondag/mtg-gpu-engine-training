// Private device interfaces between policy components, not gameplay state ABI.
// Root-origin constructor-preservation repair, extended for retained discard modes.
__device__ bool policy_announcement_choice_mode(int mode) {
    return mode == PMODE_SPELL_COST || mode == PMODE_HYBRID_CHOOSE ||
           mode == PMODE_FLASHBACK_DISCARD || mode == PMODE_ADDITIONAL_COST ||
           mode == PMODE_OR_COST_CHOOSE || mode == PMODE_OR_COST_SACRIFICE ||
           mode == PMODE_CAST_TARGET || mode == PMODE_CAST_MODE || mode == PMODE_CAST_X ||
           mode == PMODE_ACTIVATION_TARGET || mode == PMODE_LOYALTY_X ||
           mode == PMODE_ACTIVATION_COST || mode == PMODE_ACTIVATION_COST_TARGET ||
           mode == PMODE_ACTIVATION_DISCARD;
}

__device__ void policy_fault(int *meta, int error);
__device__ void policy_order_select(int *header, const int *pending, const bool *eligible,
    int *meta, const int *handle, int *command);
__device__ void policy_surveil_select(int *header, const int *objects, const int *look,
    const int *stack, const int *outcomes, int *meta, int *record, const int *handle, int *command,
    int slots);
__device__ void policy_mode_select(int *header, const int *stack, const signed char *eligible,
    const int *modes, int mode_count, int *meta, const int *record, const int *handle,
    int *command);
__device__ void policy_target_select(int *header, const int *objects, const int *stack,
    const int *options, int *meta, const int *record, const int *handle, int *command, int slots);
__device__ void policy_opening_prepare(
    int *header, const int *objects, int *meta, int *offers, int *command, int slots);
__device__ void policy_opening_select(
    int *header, const int *objects, int *meta, const int *handle, int *command);
__device__ void policy_cleanup_select(int *header, const int *objects, int *meta, int *records,
    int *selections, int selection_capacity, int *command, const int *handle, int slots);
__device__ void policy_damage_select(int *header, const int *objects, int *meta,
    const PolicyDamageInfo &info, const bool *legal, const int *events, int *record,
    int *declarations, int *command, const int *handle, int slots);
__device__ void policy_combat_select(int *header, const int *objects, int *meta, int *records,
    int *declarations, int *command, const int *handle, int slots);

__device__ void policy_priority_select(int *header, int *meta, const int *handle,
    const int *requests, int *announcements, int *command, int slots);

__device__ void policy_cast_select(int *header, const int *objects, int *meta, const int *handle,
    const int *cast_requests, const bool *targeted, const int *abilities, const int *activations,
    int activation_count, const int *bindings, const int *lease, const int *participant_domain,
    int *state, int *announcements, int *command, int slots);

__device__ bool policy_discard_mode(int mode);
__device__ void policy_effect_discard_select(int *header, const int *objects, const int *stack,
    const int *options, const int *domain, int *meta, const int *record, const int *handle,
    int *command, int slots);

__device__ void policy_entry_legend_select(int *header, const int *objects, const int *stack,
    const int *options, int *meta, const int *record, const int *handle, int *command, int slots);

__device__ void policy_resolution_select(int *header, const int *objects, const int *stack,
    const int *options, int *meta, const int *record, const int *handle, int *command, int slots);
__device__ bool policy_resolution_mode(int mode);
__device__ bool policy_named_cost_kind(int kind);
__device__ bool policy_scalar_mode(int mode);
__device__ int policy_scalar_keyword_operand(int native_keyword);
__device__ void policy_scalar_select(int *header, const int *objects, const int *stack,
    const int *domain, int *meta, const int *record, const int *handle, int *command, int slots);
__device__ void policy_activation_select(int *header, const int *objects, const int *activations,
    int activation_count, int *meta, const int *handle, int *requests, const int *sources,
    int *record, int *lease, const int *domain, int *announcements, int *command, int slots);

__device__ bool policy_entry_choice_mode(int mode);
__device__ void policy_entry_choice_select(int *h, const int *objects, const int *turn_objects,
    const int *stack, const int *options, const int *domain, int *meta, const int *record,
    const int *handle, int *announcements, int capacity, int *command, int slots);

__device__ void policy_scalar_envelope(const int *h, int *record);
__device__ bool policy_outside_mode(int mode);
__device__ void policy_outside_select(int *h, const int *objects, const int *stack,
    const int *options, const int *domain, int *meta, const int *record, const int *handle,
    int *command, int slots);
__device__ bool policy_spell_cost_mode(int mode);
__device__ bool policy_spell_cost_select(int *h, const int *objects, int *meta, const int *handle,
    int *roots, const int *bindings, const int *lease, const int *domain, int *state, int *records,
    int *announcements, int *command, int slots);
__device__ void policy_spell_cost_begin(const int *h, const int *objects, int *meta,
    const int *requests, const int *bindings, const int *lease, int *state, int selected,
    int slots);
__device__ bool policy_spell_cost_options_select(int *h, const int *objects, int *meta,
    const int *handle, int *requests, const bool *targeted, const int *bindings, const int *lease,
    const int *funded, int *state, int *records, int *announcements, int *command, int slots);

__device__ void policy_spell_cost_begin_selected(int *h, const int *objects, int *meta, int *roots,
    const int *bindings, const int *lease, int *state, int *records, int selected, int slots);

__device__ bool policy_cast_window(const int *h);
__device__ int policy_cast_actor(const int *h);
__device__ bool policy_cast_root_mode(int mode);
__device__ bool policy_resolution_cast_kind(const int *h);
__device__ bool policy_resolution_cast_root_mode(int mode);
__device__ bool policy_resolution_cast_source(const int *h, const int *object, int slot);
__device__ bool policy_resolution_cast_decline(int *h, const int *objects, const int *stack,
    int *meta, const int *records, const int *handle, int *command, int slots);

__device__ bool policy_resolution_cast_shape(
    const int *h, const int *objects, const int *stack, int slots);

// Source-zone lease tags do not confer authority; native admission does.
__device__ int policy_cast_origin_profile(const int *object) {
    return object[F_ZONE] == Z_GRAVEYARD ? POLICY_GRAVEYARD_CAST_PROFILE
           : object[F_ZONE] == Z_EXILE   ? POLICY_EXILE_CAST_PROFILE
           : object[F_ZONE] == Z_HAND    ? -1
                                         : 0;
}

__device__ bool policy_payable_invoice(const int *header, int *invoice) {
    return payable_invoice_view(header[H_ANNOUNCEMENT_ANY_TYPE], invoice, invoice);
}
