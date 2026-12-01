__device__ bool effect_prepare_target(const EffectState &state);
__device__ bool effect_exile_copy_target_set(const EffectState &state);
__device__ bool effect_cast_card_copies_budget(const EffectState &state, int budget);
__device__ bool effect_copy_source_target_until_end(const EffectState &state);
__device__ bool effect_grant_controller_legend_exempt(const EffectState &state);
__device__ bool effect_copy_source_token_delayed(
    const EffectState &state, int program, int ability);
__device__ bool effect_exile_delayed_token(const EffectState &state);

// Effect operations called only by the program executor.
// Keep these imports out of unrelated split-service compiler inputs.

__device__ bool effect_pay_source_counter_other_creatures(
    const EffectState &state, int field, int amount);

__device__ bool effect_may_pay_source_counter(const EffectState &state, int field, int cost);

__device__ bool effect_create_opponent_tokens(const EffectState &state, int definition, int count);

__device__ bool effect_return_target_tapped(const EffectState &state);

__device__ bool effect_discard_controller_group(const EffectState &state, int amount);
__device__ bool queue_discard_reflexive_trigger(
    const EffectState &state, int program, int ability, int filter);
__device__ bool queue_discard_reflexive_program(
    const EffectState &state, const int *programs, int count, int child);
__device__ bool effect_tap_target_group(const EffectState &state);

__device__ bool effect_target_player_creature_counters(
    const EffectState &state, int role, int amount);

__device__ bool effect_exile_target_card_receipt(
    const EffectState &state, int maximum_mana_value_plus_one = 0);
__device__ bool effect_return_moved_card(
    const EffectState &state, int delayed_program = -1, int delayed_ability = 0);

__device__ bool effect_create_tokens_dynamic(
    const EffectState &state, int definition, int amount_kind);
__device__ bool effect_return_surveilled_mana_value(const EffectState &state, int amount_kind);

__device__ bool effect_damage_event_subject_opponents(const EffectState &state, int amount);

__device__ bool effect_grant_target_dies_exile_this_turn(const EffectState &state);

__device__ bool effect_choose_target_hand_exile(const EffectState &state, int linked_ability);

__device__ void effect_reveal_until_permanent_random_bottom(const EffectState &state);

__device__ bool effect_register_opponent_attack_grant(
    const EffectState &state, int program, int ability);
__device__ bool effect_grant_attack_cohort(const EffectState &state, int amount, int keywords);
__device__ bool effect_untap_target_role(const EffectState &state, int role);
__device__ bool effect_read_controller_graveyard_max_mana_value(const EffectState &state);
__device__ bool effect_target_counter_value(const EffectState &state, int field);

__device__ bool effect_untap_controller_types(const EffectState &state, int types);
__device__ bool effect_counter_unless_sacrifice(const EffectState &state, int count);
__device__ bool effect_grant_land_mana_until_exile_cast(const EffectState &state, int ability);

__device__ bool effect_read_controlled_other_types_colors(const EffectState &state, int types);
__device__ bool effect_read_target_player_library_graveyard_history(const EffectState &state);

__device__ bool effect_return_moved_card_tapped_next_end(
    const EffectState &state, int program, int ability);

__device__ bool effect_discard_controller_hand(const EffectState &state);
__device__ bool effect_damage_creatures_except_controller_tokens(
    const EffectState &state, int amount);

__device__ bool effect_modify_target_until_next_turn(
    const EffectState &state, int power, int toughness);
__device__ bool effect_each_player_sacrifice_type(const EffectState &state, int types);
__device__ bool effect_discard_opponent_group(const EffectState &state, int amount);
__device__ bool effect_discard_nonland_count_predicate(
    const EffectState &state, int count, int unequal);

__device__ bool effect_random_discard_target_chosen_x(const EffectState &state);

__device__ bool effect_may_reveal_outside_distinct_pair(const EffectState &state);
__device__ bool effect_reveal_outside_distinct_pair(const EffectState &state);
__device__ bool effect_opponent_choose_revealed_to_hand(const EffectState &state);

__device__ bool effect_select_target_role(const EffectState &state, int role);
__device__ bool effect_copy_target_token(const EffectState &state);

__device__ bool effect_proliferate_controlled_planeswalker_types(const EffectState &state);

__device__ bool effect_remove_source_time_counter(const EffectState &state);
