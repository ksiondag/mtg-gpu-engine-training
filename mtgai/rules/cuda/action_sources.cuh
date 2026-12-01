__device__ bool ordinary_permanent_kind(int kind) {
    return kind == CARD_KIND_CREATURE || kind == CARD_KIND_ENCHANTMENT ||
           kind == CARD_KIND_ARTIFACT || kind == CARD_KIND_PLANESWALKER;
}

__device__ const int *card_definition(const ActionState &state, int definition) {
    return find_card_definition(state.definitions, state.definition_count, definition);
}

__device__ const int *activated_ability(const ActionState &state, int definition, int ability) {
    for (int index = 0; index < state.activation_count; ++index) {
        const int *row = state.activations + index * ACTIVATION_WORDS;
        if (row[ACTIVATION_DEFINITION] == definition && row[ACTIVATION_ABILITY] == ability) {
            return row;
        }
    }
    return nullptr;
}

// SPELL_DECLARATION_ORDINARY_ABILITY is the reserved ordinary target row.
// Modal children retain their exact nonzero printed selection identities.
// The provider supplies only a selection; the device owns profile validation.
__device__ bool select_spell_mode(const ActionState &state, int definition, int selection,
    int &program, int &target_filter, int &secondary_target_filter, int &targets_distinct,
    int &selected_modes) {
    bool modal = false;
    const int *selected = nullptr;
    for (int index = 0; index < state.spell_mode_count; ++index) {
        const int *row = state.spell_modes + index * SPELL_MODE_WORDS;
        if (row[SPELL_MODE_DEFINITION] != definition || row[SPELL_MODE_TRIGGER_PARENT]) {
            continue;
        }
        modal = true;
        if (row[SPELL_MODE_SELECTION] == selection) {
            selected = row;
        }
    }
    if (modal ? selected == nullptr : selection != SPELL_DECLARATION_ORDINARY_ABILITY) {
        fail(state.header, ERR_COMMAND);
        return false;
    }
    if (selected) {
        program = selected[SPELL_MODE_PROGRAM];
        target_filter = selected[SPELL_MODE_TARGET_FILTER];
        secondary_target_filter = selected[SPELL_MODE_SECONDARY_TARGET_FILTER];
        targets_distinct = selected[SPELL_MODE_TARGETS_DISTINCT];
        selected_modes = selected[SPELL_MODE_SELECTED_MODES];
    }
    return true;
}

// Printed ability IDs identify a family, not one occurrence. Template order
// gives the ordinal within that family, while each bound row stays independent.
__device__ bool has_subscription(const ActionState &state, int slot, int template_index) {
    const int *descriptor = state.templates + template_index * SUB_WORDS;
    int required = 1;
    for (int index = 0; index < template_index; ++index) {
        const int *earlier = state.templates + index * SUB_WORDS;
        required += earlier[SUB_DEFINITION] == descriptor[SUB_DEFINITION] &&
                    earlier[SUB_ABILITY] == descriptor[SUB_ABILITY];
    }
    int bound = 0;
    for (int index = 0; index < state.header[H_SUBSCRIPTION_COUNT]; ++index) {
        const int *row = state.subscriptions + index * SUB_WORDS;
        if (row[SUB_SOURCE_BINDING] != BIND_COPIABLE_ADDITION &&
            row[SUB_SOURCE_BINDING] != BIND_DELAYED_NEXT_END &&
            row[SUB_SOURCE_BINDING] != BIND_DELAYED_NEXT_SPELL &&
            row[SUB_SOURCE_BINDING] != BIND_DELAYED_ATTACK_DEFENSE &&
            row[SUB_SOURCE_BINDING] != BIND_DELAYED_OPPONENT_ATTACK_GRANT &&
            row[SUB_SOURCE_BINDING] != BIND_DELAYED_SOURCE_COMBAT_DRAW && row[SUB_SOURCE] == slot &&
            row[SUB_DEFINITION] == descriptor[SUB_DEFINITION] &&
            row[SUB_ABILITY] == descriptor[SUB_ABILITY]) {
            if (++bound >= required) {
                return true;
            }
        }
    }
    return false;
}

__device__ int required_subscriptions(const ActionState &state, int slot, int definition) {
    int count = 0;
    for (int index = 0; index < state.template_count; ++index) {
        const int *row = state.templates + index * SUB_WORDS;
        count += row[SUB_SOURCE_BINDING] != BIND_COPIABLE_ADDITION &&
                 row[SUB_DEFINITION] == definition && !has_subscription(state, slot, index);
    }
    return count;
}

__device__ void bind_source_abilities(const ActionState &state, int slot) {
    int *header = state.header;
    const int *obj = state.objects + slot * OBJECT_WORDS;
    bool new_lifetime = required_subscriptions(state, slot, obj[F_DEFINITION]) > 0;
    for (int index = 0; index < header[H_SUBSCRIPTION_COUNT]; ++index) {
        const int *row = state.subscriptions + index * SUB_WORDS;
        new_lifetime |= row[SUB_SOURCE_BINDING] != BIND_COPIABLE_ADDITION &&
                        row[SUB_SOURCE] == slot && row[SUB_INCARNATION] != obj[F_INCARNATION];
    }
    bool allocate = new_lifetime && obj[F_ZONE] == Z_BATTLEFIELD;
    if (allocate && !can_allocate_timestamps(header, 1)) {
        return;
    }
    for (int index = 0; index < state.template_count; ++index) {
        const int *descriptor = state.templates + index * SUB_WORDS;
        if (descriptor[SUB_SOURCE_BINDING] == BIND_COPIABLE_ADDITION ||
            descriptor[SUB_DEFINITION] != obj[F_DEFINITION] ||
            has_subscription(state, slot, index)) {
            continue;
        }
        int *row = state.subscriptions + header[H_SUBSCRIPTION_COUNT]++ * SUB_WORDS;
        for (int word = 0; word < SUB_WORDS; ++word) {
            row[word] = descriptor[word];
        }
        row[SUB_SOURCE] = slot;
        row[SUB_INCARNATION] = obj[F_INCARNATION];
        new_lifetime = true;
    }
    for (int index = 0; index < header[H_SUBSCRIPTION_COUNT]; ++index) {
        const int *row = state.subscriptions + index * SUB_WORDS;
        new_lifetime |= row[SUB_SOURCE_BINDING] != BIND_COPIABLE_ADDITION &&
                        row[SUB_SOURCE] == slot && row[SUB_INCARNATION] != obj[F_INCARNATION];
    }
    int timestamp = allocate ? ++header[H_EFFECT_TIMESTAMP] : 0;
    for (int index = 0; index < header[H_SUBSCRIPTION_COUNT]; ++index) {
        int *row = state.subscriptions + index * SUB_WORDS;
        if (row[SUB_SOURCE] != slot ||
            (row[SUB_SOURCE_BINDING] == BIND_COPIABLE_ADDITION ||
                row[SUB_SOURCE_BINDING] == BIND_DELAYED_NEXT_END ||
                row[SUB_SOURCE_BINDING] == BIND_DELAYED_NEXT_SPELL ||
                row[SUB_SOURCE_BINDING] == BIND_DELAYED_OPPONENT_ATTACK_GRANT ||
                row[SUB_SOURCE_BINDING] == BIND_DELAYED_ATTACK_DEFENSE ||
                row[SUB_SOURCE_BINDING] == BIND_DELAYED_SOURCE_COMBAT_DRAW)) {
            continue;
        }
        if (row[SUB_INCARNATION] != obj[F_INCARNATION]) {
            row[SUB_ENABLED] = 1;
        }
        if (new_lifetime) {
            row[SUB_TIMESTAMP] = timestamp;
        }
        row[SUB_INCARNATION] = obj[F_INCARNATION];
        row[SUB_CONTROLLER] = obj[F_CONTROLLER];
        row[SUB_ACTIVE] = row[SUB_ENABLED] && row[SUB_DEFINITION] == obj[F_DEFINITION] &&
                          row[SUB_SOURCE_ZONE] == obj[F_ZONE] &&
                          !ability_loss_timestamp(state.source_info->effects, state.objects,
                              state.subscriptions, header[H_SUBSCRIPTION_COUNT], slot, state.slots);
    }
}
