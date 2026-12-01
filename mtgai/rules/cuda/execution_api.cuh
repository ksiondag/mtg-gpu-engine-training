// Explicit executor/rule-service boundary, shared by both build modes.
// These views borrow the current game's arrays; no new persistent state.
struct ActionState;

__device__ bool write_until_end_effect(int *header, int *effects, int target, int incarnation,
    int kind, int power, int toughness, int keywords);

struct EffectState {
    int *header;
    int *objects;
    int *events;
    int *stack;
    int *mana;
    int *stats;
    int *effects;
    const int *look_history;
    int slots;
    int *logs;
    bool tracing;
    const ActionState *actions;
    int *pending;
};

__device__ void execute_instruction(int *header, int *objects, int *events, int *pending,
    int *stack, int *mana, int *stats, int *effects, const int *look_history, const int *programs,
    int program_count, int slots, int *logs, bool tracing, const ActionState &actions);

__device__ bool effect_grant_target_mana_cost_flashback(const EffectState &state);

// Scheduling, suspension, legality and operations remain in the shared services.
__device__ int *effect_frame(const EffectState &state);
__device__ bool effect_begin(const EffectState &state, int program_count);
__device__ bool effect_copy_source_counters_target(const EffectState &state);
__device__ bool effect_remove_target_counters_up_to(const EffectState &state, int maximum);
__device__ void effect_end(const EffectState &state);
__device__ bool effect_enter_permanent(const EffectState &state);
__device__ bool effect_sacrifice_source(const EffectState &state);
__device__ bool effect_move_source(
    const EffectState &state, int from, int to, int finality_counters = 0);
__device__ bool effect_damage_opposing_creatures_planeswalkers(
    const EffectState &state, int amount);
__device__ bool effect_damage_top_placement_owner(const EffectState &state, int amount);
__device__ bool effect_move_target(const EffectState &state, int from, int to);
__device__ bool effect_return_graveyard_with_counters(
    const EffectState &state, int source, int amount);
__device__ bool effect_source_counter(const EffectState &state, int field, int amount, bool read);
__device__ bool effect_read_look_history(const EffectState &state);
__device__ bool effect_target_counter(const EffectState &state, int field, int amount);
__device__ bool effect_target_role_plus_counter(const EffectState &state, int role, int amount);
__device__ bool effect_target_group_counter(const EffectState &state, int field, int amount);
__device__ int controller_creature_membership(const int *object, int controller);
__device__ bool effect_controller_creature_counters(
    const EffectState &state, int field, int amount, int minimum = 0);
__device__ bool effect_modify_target(const EffectState &state, int power, int toughness);
__device__ bool effect_modify_source(const EffectState &state, int power, int toughness);
__device__ bool effect_controller_creatures(
    const EffectState &state, int power, int toughness, int keywords);
__device__ bool effect_count_controller_type(const EffectState &state, int types);
__device__ bool effect_modify_target_value(const EffectState &state, int toughness);
__device__ bool effect_modify_source_value(const EffectState &state, int toughness);
__device__ bool effect_modify_controller_creatures_value(
    const EffectState &state, int toughness, int keywords);
__device__ bool effect_modify_source_entry_power(const EffectState &state);
__device__ bool effect_modify_controller_creatures(
    const EffectState &state, int power, int toughness);
__device__ bool effect_grant_controller_creatures_keywords(const EffectState &state, int keywords);
__device__ bool effect_set_base_target(const EffectState &state, int power, int toughness);
__device__ bool effect_untap_target(const EffectState &state, int reference, int tapped);
__device__ bool effect_search_basic_land(
    const EffectState &state, int types = 0, int destination = 0);
__device__ bool effect_return_event_subject(const EffectState &state);
__device__ bool effect_target_cant_be_blocked(const EffectState &state);
__device__ bool effect_untap_source(const EffectState &state);
__device__ bool effect_untap_controller_tokens(const EffectState &state);
__device__ void commit_untap(
    int *header, int *objects, int *events, int slot, int *logs, bool tracing, int instance);
__device__ bool effect_source_keywords(const EffectState &state, int keywords);
__device__ bool effect_subject_keywords(const EffectState &state, int keywords);
__device__ bool effect_target_keywords(const EffectState &state, int keywords);
__device__ bool effect_add_mana(const EffectState &state, int color, int restriction = 0);
__device__ bool spell_counter_prevented(const ActionState &state, int index);
__device__ bool effect_counter_target_spell(const EffectState &state);
__device__ bool effect_return_target_owner_hand(const EffectState &state);
__device__ bool effect_counter_unless_pay_generic(
    const EffectState &state, int amount, int original_opponent);
__device__ bool effect_counter_unless_pay_discard(const EffectState &state);
__device__ bool effect_create_tokens(const EffectState &state, int definition, int count);
__device__ bool effect_create_tapped_tokens(const EffectState &state, int definition, int count);
__device__ bool effect_may_sacrifice_controlled_type(
    const EffectState &state, int types, int mandatory_opponent = 0);
__device__ bool effect_choose_source_keyword(const EffectState &state, int allowed);
__device__ bool effect_choose_creature_type(const EffectState &state);
__device__ bool effect_destroy_except_chosen_creature_type(const EffectState &state);
__device__ bool effect_attach_source_target(const EffectState &state);
__device__ bool effect_move_target_owner_library(const EffectState &state);
__device__ bool effect_move_matching_permanents(const EffectState &state, int types, int to);
__device__ bool effect_empower(const EffectState &state, int definition, int amount);
__device__ bool capture_target_information(
    const EffectState &state, int required_types, int traits);
__device__ void begin_turn_events(int *header, int continuation);
__device__ void publish_loyalty_change(const ActionState &state, int slot, int amount, int player);
__device__ bool effect_read_target_traits(const EffectState &state, int required_types, int traits);
__device__ bool effect_read_snapshot_traits(
    const EffectState &state, int required_types, int traits);
__device__ bool effect_read_attacking(const EffectState &state);
__device__ bool effect_destroy_target(const EffectState &state, int information);
__device__ bool effect_draw_controller(const EffectState &state);
__device__ bool effect_draw_frame_controller(const EffectState &state);
__device__ bool effect_read_cast_origin(const EffectState &state, int origin);
__device__ bool effect_draw_target_player(const EffectState &state);
__device__ bool effect_lose_target_player_life(const EffectState &state, int amount);
__device__ bool effect_mill_controller(const EffectState &state, int amount, int retain = 0);
__device__ bool effect_may_return_milled_permanent(const EffectState &state);
__device__ bool effect_read_controller_zone_threshold(
    const EffectState &state, int zone, int minimum);
__device__ bool effect_may_discard(const EffectState &state);
__device__ bool effect_discard_opponent(const EffectState &state);
__device__ bool effect_reveal_target_hand(const EffectState &state);
__device__ bool effect_choose_target_hand_discard(const EffectState &state, int selector);
__device__ bool effect_selected_permanent_damage(
    const EffectState &state, int loyalty, int options);
__device__ bool effect_discard_controller(const EffectState &state);
__device__ bool effect_random_discard_controller(const EffectState &state);
__device__ void effect_look_one(const EffectState &state, int kind, int amount);
__device__ bool effect_damage_players(const EffectState &state, int amount, int recipients);
__device__ bool effect_damage_opponent(const EffectState &state, int amount);
__device__ bool effect_damage_each_player(const EffectState &state, int amount);
__device__ bool effect_damage_target(const EffectState &state, int amount);
__device__ bool effect_damage_target_result(const EffectState &state, int amount);
__device__ bool effect_damage_target_chosen_x(const EffectState &state, int role);
__device__ bool effect_empower_excess(const EffectState &state, int definition);
__device__ bool effect_damage_event_subject_controller(const EffectState &state, int amount);
__device__ bool effect_prepare_controller_creatures(const EffectState &state);
__device__ bool effect_fight_source_target(const EffectState &state);
__device__ bool effect_gain_controller(const EffectState &state, int amount);
__device__ bool effect_additional_land_play(const EffectState &state, int amount);
__device__ bool reflexive_entry(const EffectState &state, int ability, int filter);
__device__ bool queue_reflexive_trigger(
    const EffectState &state, int program, int ability, int filter);
__device__ bool queue_reflexive_program(
    const EffectState &state, const int *programs, int count, int child);
__device__ void request_optional_mana_payment(const ActionState &state, int amount);

__device__ bool effect_prepare_source(const EffectState &state, int action, int reference);
__device__ bool effect_controller_planeswalker_counters(
    const EffectState &state, int field, int amount);

__device__ bool effect_count_controller_creatures(const EffectState &state);

__device__ bool effect_fight_targets(const EffectState &state);
__device__ bool effect_read_controller_library_empty(const EffectState &state);
__device__ bool effect_win_controller(const EffectState &state);
__device__ bool effect_may(const EffectState &state);
__device__ bool effect_may_exile_self_and_named_graveyard(
    const EffectState &state, int name_key, int count);
__device__ bool effect_exile_top_optional_cast(const EffectState &state);
__device__ bool effect_create_cast_damage_emblem(
    const EffectState &state, int program, int ability);
__device__ bool effect_shuffle_source_owner_library(const EffectState &state);
__device__ bool effect_shuffle_target_owner_library(const EffectState &state);
__device__ bool effect_pay_controller_life(const EffectState &state);
__device__ bool effect_draw_controller_value(const EffectState &state);

__device__ bool effect_read_entry_subject_mountain(const EffectState &state);

__device__ bool effect_return_graveyard_nonland_permanents(const EffectState &state);

__device__ bool effect_count_controller_islands(const EffectState &state);
__device__ bool effect_register_source_combat_draw(
    const EffectState &state, int program, int ability);

__device__ bool effect_register_attack_defense(const EffectState &state, int program, int ability);
__device__ bool effect_modify_event_subject(const EffectState &state, int power, int toughness);
__device__ bool effect_exile_opponent_libraries_except_bottom(const EffectState &state);

__device__ bool effect_read_controller_discard_history(const EffectState &state);
__device__ bool effect_event_subject_counter_value(const EffectState &state, int field);

__device__ bool effect_count_controller_zone_cards(const EffectState &state, int zone, int sign);
__device__ bool effect_destroy_matching_permanents(
    const EffectState &state, int types, int mana_value_bound);

__device__ bool effect_may_player_apnap(const EffectState &state, int order, int reserved);
__device__ bool effect_discard_chosen_hands(const EffectState &state, int first, int second);
__device__ bool effect_draw_chosen_player_apnap(const EffectState &state, int order, int reserved);

__device__ bool effect_create_token_cohort(const EffectState &state, int definition, int count);
__device__ bool effect_created_token_zone_counters(const EffectState &state, int zone, int divisor);
