// Development rules services. Card identities and ability numbers are data.
// One warp owns a game. There are no barriers or mutable queues shared by games.

#include "common.cuh"
#include "readiness_api.cuh"
#include "readiness.cuh"
#include "characteristics_api.cuh"
#include "counter_placement_api.cuh"
#include "cast_history.cuh"
#include "land_permissions.cuh"
#include "life.cuh"
#include "combat_api.cuh"
#include "source_information_api.cuh"
#include "movement_api.cuh"
#include "player_rules_api.cuh"
#include "execution_api.cuh"
#include "executor_imports.cuh"
#include "spell_copy_api.cuh"
#include "spell_copy_imports.cuh"
#include "action_state_api.cuh"
#include "mana_observation.cuh"
#include "entry_api.cuh"
#include "token_creation_api.cuh"
#include "legend_api.cuh"
#include "information_api.cuh"
#include "mana_sources_api.cuh"
#include "announcement_api.cuh"
#include "resolution_cast_api.cuh"
#include "activation_costs_api.cuh"

#include "target_api.cuh"
#include "card_colors.cuh"
#include "stack_targets.cuh"
#include "target.cuh"
#include "source_information.cuh"
#include "granted_loyalty.cuh"
#include "spell_copy_snapshots.cuh"

#include "trigger_placement.cuh"

__device__ void finish_event_group(int *header, int *objects, int *subscriptions, int *pending,
    int *stack, int slots, int *logs, bool tracing, const ActionState &actions) {
    // Candidate subscriptions retain the before-event membership until every
    // occurrence of the simultaneous group has been matched.
    for (int index = 0; index < header[H_SUBSCRIPTION_COUNT]; ++index) {
        int *subscription = subscriptions + index * SUB_WORDS;
        if (subscription[SUB_SOURCE_BINDING] == BIND_DELAYED_NEXT_END) {
            continue;
        }
        if (subscription[SUB_SOURCE_BINDING] == BIND_DELAYED_NEXT_SPELL) {
            // CR603.7e: source departure/control/ability loss does not rebind it.
            if (subscription[SUB_HISTORY_TURN] != header[H_TURN]) {
                subscription[SUB_ACTIVE] = subscription[SUB_ENABLED] = 0;
            }
            continue;
        }
        if (subscription[SUB_SOURCE_BINDING] == BIND_DELAYED_SOURCE_COMBAT_DRAW) {
            if (subscription[SUB_HISTORY_TURN] != header[H_TURN]) {
                subscription[SUB_ACTIVE] = subscription[SUB_ENABLED] = 0;
            }
            continue;
        }
        if (subscription[SUB_SOURCE_BINDING] == BIND_DELAYED_OPPONENT_ATTACK_GRANT ||
            subscription[SUB_SOURCE_BINDING] == BIND_DELAYED_ATTACK_DEFENSE) {
            if (header[H_TURN] > subscription[SUB_HISTORY_TURN] &&
                header[H_ACTIVE] == subscription[SUB_CONTROLLER]) {
                subscription[SUB_ACTIVE] = subscription[SUB_ENABLED] = 0;
            }
            continue;
        }
        const int *object = objects + subscription[SUB_SOURCE] * OBJECT_WORDS;
        if (subscription[SUB_SOURCE_BINDING] == BIND_COPIABLE_ADDITION) {
            subscription[SUB_CONTROLLER] = object[F_CONTROLLER];
            subscription[SUB_ACTIVE] =
                subscription[SUB_ENABLED] &&
                live_source(
                    objects, subscription[SUB_SOURCE], subscription[SUB_INCARNATION], slots) &&
                object[F_DEFINITION] == subscription[SUB_DEFINITION] &&
                !ability_loss_timestamp(actions.source_info->effects, objects, subscriptions,
                    header[H_SUBSCRIPTION_COUNT], subscription[SUB_SOURCE], slots);
            continue;
        }
        if (subscription[SUB_INCARNATION] != object[F_INCARNATION]) {
            subscription[SUB_ENABLED] = 1;
        }
        subscription[SUB_INCARNATION] = object[F_INCARNATION];
        subscription[SUB_CONTROLLER] =
            subscription[SUB_SOURCE_ZONE] == Z_BATTLEFIELD ? object[F_CONTROLLER] : object[F_OWNER];
        subscription[SUB_ACTIVE] =
            subscription[SUB_ENABLED] && object[F_ZONE] == subscription[SUB_SOURCE_ZONE] &&
            object[F_DEFINITION] == subscription[SUB_DEFINITION] &&
            !ability_loss_timestamp(actions.source_info->effects, objects, subscriptions,
                header[H_SUBSCRIPTION_COUNT], subscription[SUB_SOURCE], slots);
    }
    if (header[H_ANNOUNCEMENT_FRAME]) {
        // CR603.2/603.3: detect occurrences during mana activation now, but
        // defer stack placement, state-based actions and priority until the
        // locked spell/ability is complete. Every occurrence was matched, so
        // this bounded scratch window can be reused by the next mana ability.
        header[H_EVENT_COUNT] = 0;
        header[H_EVENT] = header[H_SCAN] = 0;
        header[H_MODE] = M_ANNOUNCEMENT;
        return;
    }
    if (schedule_zone_returns(actions)) {
        return;
    }
    if (header[H_CONTINUATION] == CONT_RESOLVE_EFFECT) {
        // Detection may happen inside resolution. Stack placement and priority
        // wait until the whole resolving ability has finished.
        header[H_CONTINUATION] = CONT_PLACE_TRIGGERS;
        header[H_MODE] = M_RESOLVE;
        return;
    }
    if (header[H_CONTINUATION] == CONT_CLEANUP) {
        header[H_CONTINUATION] = CONT_PLACE_TRIGGERS;
        header[H_MODE] = M_CLEANUP;
        return;
    }
    if (header[H_CONTINUATION] == CONT_TURN_ACTION) {
        // Beginning-of-step triggers have been detected, but automatic actions
        // or declarations must finish before stack placement and priority.
        header[H_CONTINUATION] = CONT_PLACE_TRIGGERS;
        header[H_MODE] = M_TURN_ACTION;
        trace(header, logs, T_TURN_ACTION, 0, 0, 0, header[H_TURN_STEP], header[H_TURN],
            header[H_BOUNDARY_GROUP], tracing);
        return;
    }
    header[H_MODE] = M_STABILIZE;
}

#include "movement.cuh"
#include "player_rules.cuh"
#include "counter_placement.cuh"

__device__ void apply_proliferate_choice(const ActionState &state, const int *command);

// Included in the small development translation unit by runtime.source().
#include "restricted_mana.cuh"
#include "turn.cuh"
#include "library_api.cuh"
#include "look_api.cuh"
#include "look_imports.cuh"
#include "library_banks.cuh"
#include "library.cuh"
#include "attachments.cuh"
#include "characteristics.cuh"
#include "preparation_links.cuh"
#include "state.cuh"
#include "combat.cuh"
#include "blocking.cuh"
#include "combat_damage.cuh"
#include "damage_assignment.cuh"
#include "turn_actions.cuh"
#include "mana_cost.cuh"
#include "action_sources.cuh"
#include "tap_costs.cuh"
#include "mana_sources.cuh"
#include "loyalty.cuh"
#include "discard_events.cuh"
#include "activation_costs.cuh"
#include "spell_cost.cuh"
#include "entry_counters.cuh"
#include "preparation.cuh"
#include "entry_policy.cuh"
#include "resolution_choice.cuh"
#include "entry_choice.cuh"
#include "entry_behold_query.cuh"
#include "legend_rule.cuh"
#include "actions.cuh"
#include "announcement.cuh"
#include "permanent_entry.cuh"
#include "graveyard_entry.cuh"
#include "zone_duration.cuh"
#include "token_creation_imports.cuh"
#include "token_creation.cuh"
#include "draw.cuh"
#include "opening.cuh"
#include "resolution_payment_api.cuh"
#include "stack_payment.cuh"
#include "optional_payment.cuh"
#include "object_choice.cuh"

#include "command_dispatch_api.cuh"
#include "command_dispatch_imports.cuh"
#include "command_dispatch.cuh"

#include "continuous_effects.cuh"
#include "effects.cuh"
#include "dynamic_modifiers.cuh"
#include "library_exile.cuh"
#include "spell_copy.cuh"
#include "counter_copy.cuh"
#include "counter_removal_api.cuh"
#include "counter_removal_imports.cuh"
#include "counter_removal.cuh"
#include "keyword_choice.cuh"
#include "discard.cuh"
#include "group_movement.cuh"
#include "creature_type_choice.cuh"
#include "library_placement.cuh"
#include "basic_land_search_api.cuh"
#include "basic_land_search.cuh"
#include "library_shuffle.cuh"
#include "empower.cuh"
#include "information.cuh"
#include "reflexive.cuh"
#include "mill.cuh"
#include "equipment_effects.cuh"
#include "look.cuh"
#include "library_reveal.cuh"
#include "noncombat.cuh"
#include "land_effects.cuh"
#include "outside_choice.cuh"
#include "effect_programs.cuh"

__device__ bool apply_entry_behold_answer(const ActionState &state, const int *command,
    const int *announcements, int capacity, const int *observations);

extern "C" __global__ void rules_advance(int *all_headers, int *all_objects, int *all_subscriptions,
    int *all_events, int *all_pending, int *all_stack, int *all_mana, int *all_stats,
    int *all_effects, int *all_look_history, int *all_look_known, int *all_look_state,
    const int *all_look_observations, int *all_target_options, int *all_combat,
    const int *all_declarations, int *all_permissions, int *all_turn_objects,
    const int *all_draw_observations, const int *all_public_move_observations,
    int public_move_observation_capacity, const int *all_selections, int selection_capacity,
    const int *all_announcements, int announcement_capacity, const int *all_payments,
    int payment_capacity, const int *all_action_observations, int *all_resolution_snapshot,
    const int *definitions, int definition_count, const int *activations, int activation_count,
    const int *spell_modes, int spell_mode_count, const int *templates, int template_count,
    const int *all_commands, const int *all_moves, const int *programs,
    const int *source_requirements, int *all_source_lki, int *all_trace, int games, int slots,
    int move_capacity, int program_count, int budget, int tracing, const int *public_colors,
    int public_color_count, int *all_restricted_mana, const int *all_restricted_spends,
    int restricted_spend_capacity, const int *all_search_observations,
    const int *search_definitions, int search_definition_count, int search_observation_capacity,
    int *all_spell_copy_snapshots, int *all_library_positions, int library_position_banks,
    const int *work_budgets, int *all_mana_observations, int mana_observation_capacity) {
    int thread = blockIdx.x * blockDim.x + threadIdx.x;
    int game = thread / 32, lane = thread % 32;
    if (game >= games || work_budgets[game] <= 0) {
        return;
    }
    int *header = all_headers + game * HEADER_WORDS;
    int *objects = all_objects + (long long)game * slots * OBJECT_WORDS;
    int *subscriptions = all_subscriptions + game * SUBSCRIPTIONS * SUB_WORDS;
    int *events = all_events + game * EVENTS * EVENT_WORDS;
    int *pending = all_pending + game * QUEUE * FRAME_WORDS;
    int *stack = all_stack + game * QUEUE * FRAME_WORDS;
    int *mana = all_mana + game * MANA_WORDS;
    int *stats = all_stats + (long long)game * slots * STAT_WORDS;
    int *effects = all_effects + game * EFFECTS * EFFECT_WORDS;
    int *look_history = all_look_history + game * PLAYER_COUNT;
    int *target_options = all_target_options + (long long)game * slots;
    int *combat = all_combat + (long long)game * slots * COMBAT_WORDS;
    const int *declarations = all_declarations + game * DECLARATIONS * DECLARATION_WORDS;
    int *permissions = all_permissions + game * PLAYER_COUNT * ACTION_COUNT;
    int *turn_objects = all_turn_objects + (long long)game * slots * TURN_OBJECT_WORDS;
    const int *observations =
        all_draw_observations + game * DRAW_OBSERVATIONS * DRAW_OBSERVATION_WORDS;
    const int *selections = all_selections + game * selection_capacity * SELECTION_WORDS;
    const int *announcements =
        all_announcements + game * announcement_capacity * ANNOUNCEMENT_WORDS;
    const int *payments = all_payments + game * payment_capacity * PAYMENT_SOURCE_WORDS;
    const int *action_observations =
        all_action_observations + game * ACTION_OBSERVATIONS * ACTION_OBSERVATION_WORDS;
    int *logs = tracing ? all_trace + game * TRACES * TRACE_WORDS : all_trace;
    const int *commands = all_commands + game * COMMANDS * COMMAND_WORDS;
    const int *moves = all_moves + game * move_capacity * MOVE_WORDS;
    const SourceInfoState source_info = {header, objects, stats, subscriptions, pending, stack,
        source_requirements, program_count,
        all_source_lki + game * SOURCE_FACTS * SOURCE_FACT_WORDS, effects, slots, definitions,
        definition_count, 0, 0, -1, turn_objects, {public_colors, public_color_count},
        search_definitions, search_definition_count};
    const ActionState actions = {header, objects, subscriptions, events, stack, mana, stats, combat,
        turn_objects, definitions, definition_count, activations, activation_count, spell_modes,
        spell_mode_count, templates, template_count, slots, logs, bool(tracing), observations,
        all_resolution_snapshot + game * SNAPSHOT_WORDS, &source_info,
        all_look_known + game * PLAYER_COUNT, look_history,
        all_look_state + game * LOOK_STATE_WORDS,
        all_look_observations + game * LOOK_OBSERVATIONS * LOOK_OBSERVATION_WORDS, target_options,
        all_public_move_observations +
            (long long)game * public_move_observation_capacity * PUBLIC_MOVE_WORDS,
        {public_colors, public_color_count}, all_restricted_mana + game * RESTRICTED_MANA_WORDS,
        all_restricted_spends + game * restricted_spend_capacity * RESTRICTED_SPEND_WORDS,
        restricted_spend_capacity,
        all_search_observations +
            (long long)game * search_observation_capacity * SEARCH_OBSERVATION_WORDS,
        search_definitions, search_definition_count, search_observation_capacity,
        all_spell_copy_snapshots +
            (long long)game * SPELL_COPY_SNAPSHOTS * SPELL_COPY_SNAPSHOT_WORDS,
        effects, all_library_positions + (long long)game * library_position_banks * slots * 2,
        library_position_banks, programs,
        {mana_observation_capacity
                ? all_mana_observations +
                      (long long)game *
                          (3 + (long long)mana_observation_capacity * MANA_OBSERVATION_WORDS)
                : nullptr,
            mana_observation_capacity}};
    int game_budget = min(budget, work_budgets[game]);
    for (int work = 0; work < game_budget; ++work) {
        __syncwarp();
        int mode = header[H_MODE];
        if (mode == M_ERROR || mode == M_FINISHED) {
            break;
        }
        if (header[H_COMMAND] < header[H_COMMAND_COUNT] &&
            (commands[header[H_COMMAND] * COMMAND_WORDS] == CMD_CONCEDE ||
                commands[header[H_COMMAND] * COMMAND_WORDS] == CMD_EXTERNAL_TIMEOUT)) {
            if (lane == 0) {
                const int *input = commands + header[H_COMMAND] * COMMAND_WORDS;
                if (input[0] == CMD_EXTERNAL_TIMEOUT) {
                    apply_external_timeout(header, input, logs, tracing);
                } else {
                    apply_concession(header, input, logs, tracing);
                }
            }
            continue;
        }
        if (mode == M_OPENING) {
            if (header[H_COMMAND] >= header[H_COMMAND_COUNT]) {
                break;
            }
            int before = header[H_COMMAND];
            if (lane == 0) {
                const int *input = commands + header[H_COMMAND] * COMMAND_WORDS;
                if (input[0] != CMD_OPENING) {
                    fail(header, ERR_COMMAND);
                } else {
                    apply_opening(actions, input);
                }
            }
            __syncwarp();
            if (header[H_MODE] == M_OPENING && header[H_COMMAND] == before) {
                break;
            }
            continue;
        }
        if (mode == M_CHANCE_OBSERVATION) {
            if (header[H_COMMAND] >= header[H_COMMAND_COUNT]) {
                break;
            }
            if (lane == 0) {
                apply_random_discard_observation(
                    actions, commands + header[H_COMMAND] * COMMAND_WORDS);
            }
            continue;
        }
        if (mode == M_OBJECT_CHOICE) {
            if (header[H_COMMAND] >= header[H_COMMAND_COUNT]) {
                break;
            }
            if (lane == 0) {
                const int *answer = commands + header[H_COMMAND] * COMMAND_WORDS;
                if (answer[C_KIND] == CMD_OBSERVE_LIBRARY_PLACEMENT) {
                    apply_library_placement_observation(actions, answer);
                } else if (header[H_CHOICE_KIND] == CHOICE_KIND_RESOLUTION_CAST ||
                           header[H_CHOICE_KIND] == CHOICE_KIND_RESOLUTION_COPY_CAST) {
                    if (answer[C_KIND] == CMD_ANNOUNCE ||
                        answer[C_KIND] == CMD_BEGIN_ANNOUNCEMENT) {
                        apply_command(header, objects, subscriptions, events, pending, stack, mana,
                            look_history, target_options, stats, effects, combat, declarations,
                            selections, selection_capacity, commands, moves, move_capacity, slots,
                            logs, tracing, actions, announcements, payments, payment_capacity,
                            action_observations);
                    } else {
                        apply_resolution_answer(actions, answer);
                    }
                } else if (header[H_CHOICE_KIND] == CHOICE_KIND_MANA_COLOR) {
                    apply_mana_color_answer(actions, answer);
                } else if (header[H_CHOICE_KIND] == CHOICE_KIND_LEGEND_KEEP) {
                    apply_legend_keep_choice(actions, answer);
                } else if (header[H_CHOICE_KIND] == CHOICE_KIND_ENTRY_BEHOLD) {
                    int index = header[H_ENTRY_ANNOUNCEMENT];
                    int player = header[H_CHOICE_PLAYER];
                    bool land = !header[H_CHOICE_FRAME] && header[H_CHOICE_FILTER] != M_ZONE_RETURN;
                    if (apply_entry_behold_answer(actions, answer, announcements,
                            announcement_capacity, action_observations) &&
                        land) {
                        announce_action(actions, announcements + index * ANNOUNCEMENT_WORDS, player,
                            payments, payment_capacity, action_observations);
                    }
                } else if (header[H_CHOICE_KIND] == CHOICE_KIND_ENTRY_COPY) {
                    apply_entry_copy_answer(actions, answer);
                } else if (header[H_CHOICE_KIND] == CHOICE_KIND_ENTRY_COLOR) {
                    int index = header[H_ENTRY_ANNOUNCEMENT];
                    int player = header[H_CHOICE_PLAYER];
                    bool land =
                        header[H_CHOICE_FRAME] == 0 && header[H_CHOICE_FILTER] != M_ZONE_RETURN;
                    if (apply_entry_color_answer(actions, answer) && land) {
                        announce_action(actions, announcements + index * ANNOUNCEMENT_WORDS, player,
                            payments, payment_capacity, action_observations);
                    }
                } else if (header[H_CHOICE_KIND] == CHOICE_KIND_SPELL_COPY_TARGET) {
                    apply_spell_copy_target_answer(actions, answer);
                } else if (header[H_CHOICE_KIND] == CHOICE_KIND_LIBRARY_PLACEMENT ||
                           header[H_CHOICE_KIND] == CHOICE_KIND_OPTIONAL_LIFE_PAYMENT ||
                           header[H_CHOICE_KIND] == CHOICE_KIND_MAY ||
                           header[H_CHOICE_KIND] == CHOICE_KIND_CREATURE_TYPE) {
                    apply_resolution_answer(actions, answer);
                } else if (header[H_CHOICE_KIND] == CHOICE_KIND_OUTSIDE_MAY) {
                    apply_outside_optional(actions, answer, action_observations);
                } else if (header[H_CHOICE_KIND] == CHOICE_KIND_OUTSIDE_PAIR ||
                           header[H_CHOICE_KIND] == CHOICE_KIND_OUTSIDE_PICK) {
                    apply_outside_choice(actions, answer);
                } else if (header[H_CHOICE_KIND] == CHOICE_KIND_NAMED_GRAVEYARD_EXILE_COST) {
                    apply_named_graveyard_exile_choice(actions, answer);
                } else if (header[H_CHOICE_KIND] == CHOICE_KIND_BASIC_LAND_SEARCH ||
                           header[H_CHOICE_KIND] == CHOICE_KIND_DISTINCT_BASIC_LAND_SEARCH ||
                           header[H_CHOICE_KIND] == CHOICE_KIND_LAND_BATTLEFIELD_GROUP_SEARCH ||
                           header[H_CHOICE_KIND] == CHOICE_KIND_CREATURE_TYPE_SEARCH ||
                           header[H_CHOICE_KIND] == CHOICE_KIND_ENCHANTMENT_SEARCH ||
                           header[H_CHOICE_KIND] == CHOICE_KIND_PLANESWALKER_SEARCH ||
                           header[H_CHOICE_KIND] == CHOICE_KIND_LAND_GRAVEYARD_SEARCH ||
                           header[H_CHOICE_KIND] == CHOICE_KIND_PRIVATE_CARD_SEARCH ||
                           header[H_CHOICE_KIND] == CHOICE_KIND_COLORLESS_CREATURE_SEARCH) {
                    apply_basic_land_search_choice(actions, answer);
                } else if (header[H_CHOICE_KIND] == CHOICE_KIND_OPTIONAL_DISCARD ||
                           header[H_CHOICE_KIND] == CHOICE_KIND_MANDATORY_DISCARD ||
                           header[H_CHOICE_KIND] == CHOICE_KIND_REVEALED_HAND_DISCARD ||
                           header[H_CHOICE_KIND] == CHOICE_KIND_GROUPED_DISCARD) {
                    apply_discard_choice(actions, answer);
                } else if (header[H_CHOICE_KIND] == CHOICE_KIND_PROLIFERATE) {
                    apply_proliferate_choice(actions, answer);
                } else if (header[H_CHOICE_KIND] == CHOICE_KIND_COUNTER_REMOVAL) {
                    apply_counter_removal_choice(actions, answer);
                } else if (header[H_CHOICE_KIND] == CHOICE_KIND_KEYWORD) {
                    apply_keyword_choice(actions, answer);
                } else if (header[H_CHOICE_KIND] == CHOICE_KIND_OPTIONAL_MANA_PAYMENT) {
                    apply_optional_mana_payment(
                        actions, answer, announcements, payments, payment_capacity);
                } else {
                    apply_object_choice(actions, answer);
                }
            }
        } else if (mode == M_UNLESS_PAYMENT) {
            if (header[H_COMMAND] >= header[H_COMMAND_COUNT]) {
                break;
            }
            if (lane == 0) {
                if (commands[header[H_COMMAND] * COMMAND_WORDS + C_KIND] != CMD_PAY_UNLESS) {
                    fail(header, ERR_COMMAND);
                } else {
                    apply_command(header, objects, subscriptions, events, pending, stack, mana,
                        look_history, target_options, stats, effects, combat, declarations,
                        selections, selection_capacity, commands, moves, move_capacity, slots, logs,
                        tracing, actions, announcements, payments, payment_capacity,
                        action_observations);
                }
            }
        } else if (mode == M_DAMAGE_ASSIGNMENT) {
            if (header[H_COMMAND] >= header[H_COMMAND_COUNT]) {
                break;
            }
            if (lane == 0) {
                if (commands[header[H_COMMAND] * COMMAND_WORDS + C_KIND] != CMD_ASSIGN_DAMAGE) {
                    fail(header, ERR_COMMAND);
                } else {
                    apply_command(header, objects, subscriptions, events, pending, stack, mana,
                        look_history, target_options, stats, effects, combat, declarations,
                        selections, selection_capacity, commands, moves, move_capacity, slots, logs,
                        tracing, actions, announcements, payments, payment_capacity,
                        action_observations);
                }
            }
        } else if (mode == M_TURN_ACTION) {
            bool damage = header[H_TURN_STEP] == STEP_FIRST_STRIKE_DAMAGE ||
                          header[H_TURN_STEP] == STEP_COMBAT_DAMAGE;
            if (header[H_TURN_CYCLE] && header[H_TURN_STEP] == STEP_UNTAP) {
                if (lane == 0) {
                    if (header[H_UNTAP_DONE]) {
                        advance_boundary(header, objects, stats, effects, combat, slots, events,
                            mana, look_history, logs, tracing, actions.look_known, subscriptions,
                            actions.restricted_mana,
                            {actions.definitions, actions.definition_count, actions.colors,
                                actions.search_definitions, actions.search_definition_count},
                            actions.mana_observer);
                    } else {
                        untap_permanents(effects, header, objects, turn_objects, events, slots,
                            logs, tracing, subscriptions);
                    }
                }
            } else if (header[H_TURN_CYCLE] && header[H_TURN_STEP] == STEP_DRAW) {
                if (lane == 0) {
                    draw_card_for(actions, header[H_ACTIVE], CONT_PLACE_TRIGGERS);
                }
                __syncwarp();
                if (header[H_MODE] == M_TURN_ACTION) {
                    break;
                }
            } else if (damage && header[H_COMBAT_KNOWN]) {
                if (lane == 0) {
                    combat_damage(header, objects, stats, effects, combat, events, slots, logs,
                        tracing, subscriptions,
                        {actions.definitions, actions.definition_count, actions.colors,
                            actions.search_definitions, actions.search_definition_count});
                }
            } else {
                if (header[H_COMMAND] >= header[H_COMMAND_COUNT]) {
                    break;
                }
                int kind = commands[header[H_COMMAND] * COMMAND_WORDS + C_KIND];
                if (kind != CMD_DECLARE_ATTACKERS && kind != CMD_DECLARE_BLOCKERS &&
                    kind != CMD_DISCARD_TO_LIMIT) {
                    break; // An unsupported turn action cannot be acknowledged by passing.
                }
                if (lane == 0) {
                    apply_command(header, objects, subscriptions, events, pending, stack, mana,
                        look_history, target_options, stats, effects, combat, declarations,
                        selections, selection_capacity, commands, moves, move_capacity, slots, logs,
                        tracing, actions, announcements, payments, payment_capacity,
                        action_observations);
                }
            }
        } else if (mode == M_ZONE_RETURN) {
            if (lane == 0) {
                process_zone_returns(actions);
            }
        } else if (mode == M_MATCH) {
            if (!header[H_EVENT_COUNT]) {
                if (lane == 0) {
                    finish_event_group(header, objects, subscriptions, pending, stack, slots, logs,
                        tracing, actions);
                }
                continue;
            }
            int index = header[H_SCAN] + lane;
            const int *event = events + header[H_EVENT] * EVENT_WORDS;
            const int *subscription = index < header[H_SUBSCRIPTION_COUNT]
                                          ? subscriptions + index * SUB_WORDS
                                          : subscriptions;
            ListenerSource source = listener_source(subscription, event, objects, slots);
            bool current_world =
                event[E_KIND] == EV_SPELL_CAST || event[E_KIND] == EV_BLOCK_DECLARED ||
                subscription[SUB_PREDICATE] == PRED_SOURCE_RECEIVES_DAMAGE_GROUP ||
                (event[E_KIND] == EV_ZONE_CHANGED && event[E_TO_ZONE] == Z_BATTLEFIELD);
            if (current_world && subscription[SUB_SOURCE_BINDING] != BIND_EQUIPPED_CREATURE &&
                subscription[SUB_SOURCE_BINDING] != BIND_DELAYED_NEXT_END &&
                subscription[SUB_SOURCE_BINDING] != BIND_DELAYED_NEXT_SPELL &&
                subscription[SUB_SOURCE_BINDING] != BIND_DELAYED_ATTACK_DEFENSE &&
                subscription[SUB_SOURCE_BINDING] != BIND_DELAYED_OPPONENT_ATTACK_GRANT &&
                subscription[SUB_SOURCE_BINDING] != BIND_DELAYED_SOURCE_COMBAT_DRAW &&
                ability_loss_timestamp(effects, objects, subscriptions,
                    header[H_SUBSCRIPTION_COUNT], source.slot, slots)) {
                source.active = false;
            }
            if (subscription[SUB_SOURCE_BINDING] == BIND_EQUIPPED_CREATURE) {
                int loss = ability_loss_timestamp(effects, objects, subscriptions,
                    header[H_SUBSCRIPTION_COUNT], source.slot, slots);
                if ((loss && subscription[SUB_TIMESTAMP] <= loss) ||
                    ability_loss_timestamp(effects, objects, subscriptions,
                        header[H_SUBSCRIPTION_COUNT], subscription[SUB_SOURCE], slots)) {
                    source.active = false;
                }
            }
            int result =
                index < header[H_SUBSCRIPTION_COUNT]
                    ? matches(subscription, event, objects, slots, header, source, source_info)
                    : 0;
            long long received_damage = 0;
            if (result == 1 && subscription[SUB_PREDICATE] == PRED_SOURCE_RECEIVES_DAMAGE_GROUP) {
                // One trigger per recipient and simultaneous damage occurrence.
                // Sum only committed positive packets of this physical lifetime.
                for (int e = 0; e < header[H_EVENT_COUNT]; ++e) {
                    const int *packet = events + e * EVENT_WORDS;
                    if ((packet[E_KIND] == EV_COMBAT_DAMAGE_CREATURE ||
                            packet[E_KIND] == EV_COMBAT_DAMAGE_PLANESWALKER ||
                            packet[E_KIND] == EV_NONCOMBAT_DAMAGE_PERMANENT) &&
                        packet[E_GROUP] == event[E_GROUP] && packet[E_TURN] == event[E_TURN] &&
                        packet[E_AMOUNT] > 0 && packet[E_RECIPIENT] == source.slot &&
                        packet[E_RECIPIENT_INCARNATION] == source.incarnation) {
                        if (e < header[H_EVENT]) {
                            result = 0;
                        }
                        received_damage += packet[E_AMOUNT];
                    }
                }
                if (received_damage >= 2147483647LL) {
                    result = -3;
                }
            }
            // CR509.3a: a blocks trigger occurs once per blocking creature,
            // independent of how many attacker/blocker relationship rows exist.
            if (result == 1 && event[E_KIND] == EV_BLOCK_DECLARED) {
                for (int earlier = 0; earlier < header[H_EVENT]; ++earlier) {
                    const int *packet = events + earlier * EVENT_WORDS;
                    if (packet[E_KIND] == EV_BLOCK_DECLARED && packet[E_GROUP] == event[E_GROUP] &&
                        packet[E_SUBJECT] == event[E_SUBJECT] &&
                        packet[E_INCARNATION] == event[E_INCARNATION]) {
                        result = 0;
                        break;
                    }
                }
            }
            if (result == 1 &&
                (subscription[SUB_PREDICATE] == PRED_OPPONENT_COMBAT_DURING_CONTROLLER_TURN ||
                    subscription[SUB_PREDICATE] == PRED_OPPONENT_NONCOMBAT_DAMAGE_GROUP)) {
                for (int earlier = 0; earlier < header[H_EVENT]; ++earlier) {
                    const int *packet = events + earlier * EVENT_WORDS;
                    if (packet[E_KIND] == event[E_KIND] && packet[E_AMOUNT] > 0 &&
                        packet[E_PLAYER] >= 0 && packet[E_PLAYER] < PLAYER_COUNT &&
                        packet[E_PLAYER] != source.controller &&
                        packet[E_GROUP] == event[E_GROUP] && packet[E_TURN] == event[E_TURN]) {
                        result = 0;
                        break;
                    }
                }
            }
            // One group trigger per attacked opponent; retain its complete cohort below.
            if (result == 1 &&
                subscription[SUB_SOURCE_BINDING] == BIND_DELAYED_OPPONENT_ATTACK_GRANT) {
                for (int earlier = 0; earlier < header[H_EVENT]; ++earlier) {
                    const int *packet = events + earlier * EVENT_WORDS;
                    if (packet[E_KIND] == EV_ATTACK_DECLARED && packet[E_GROUP] == event[E_GROUP] &&
                        packet[E_DEFENDER_KIND] == DEFENDER_PLAYER &&
                        packet[E_DEFENDER] == event[E_DEFENDER]) {
                        result = 0;
                        break;
                    }
                }
            }
            unsigned int unknown = __ballot_sync(0xffffffffU, result == -1);
            unsigned int unsupported = __ballot_sync(0xffffffffU, result == -2);
            unsigned int damage_overflow = __ballot_sync(0xffffffffU, result == -3);
            if (unknown || unsupported || damage_overflow) {
                if (lane == 0) {
                    fail(header, damage_overflow ? ERR_CAPACITY
                                 : unsupported   ? ERR_PROGRAM
                                                 : ERR_UNKNOWN);
                }
                continue;
            }
            bool match = result == 1;
            unsigned int mask = __ballot_sync(0xffffffffU, match);
            int count = __popc(mask), base = header[H_PENDING_COUNT],
                instance = header[H_NEXT_INSTANCE];
            if (base + count > QUEUE || instance > 2147483647 - count) {
                if (lane == 0) {
                    fail(header, ERR_CAPACITY);
                }
                continue;
            }
            unsigned int lower = lane ? ((1U << lane) - 1U) : 0U;
            int rank = __popc(mask & lower);
            // Find all free destinations before any lane writes. Pending rows
            // may have holes while targeting generates a later placement wave.
            int destination = match ? free_pending_slot(pending, rank) : -1;
            unsigned int missing = __ballot_sync(0xffffffffU, match && destination < 0);
            if (missing) {
                if (lane == 0) {
                    fail(header, ERR_CAPACITY);
                }
                continue;
            }
            bool delayed = match && subscription[SUB_SOURCE_BINDING] == BIND_DELAYED_NEXT_SPELL;
            const bool replicate = match && subscription[SUB_PREDICATE] == PRED_REPLICATE_CAST;
            bool copying = match && (delayed || replicate ||
                                        subscription[SUB_PREDICATE] == PRED_PREPARE_SPELL_CAST);
            unsigned int delayed_mask = __ballot_sync(0xffffffffU, copying);
            int copy_snapshot =
                copying ? available_spell_copy_snapshot(actions, __popc(delayed_mask & lower)) : -1;
            unsigned int missing_copy = __ballot_sync(0xffffffffU, copying && copy_snapshot < 0);
            if (missing_copy) {
                if (lane == 0) {
                    fail(header, ERR_CAPACITY);
                }
                continue;
            }
            // Preflight the whole warp's inert recipient receipts before publishing frames.
            bool attack_grant =
                match && subscription[SUB_SOURCE_BINDING] == BIND_DELAYED_OPPONENT_ATTACK_GRANT;
            unsigned int attack_mask = __ballot_sync(0xffffffffU, attack_grant);
            if (lane == 0 && attack_mask) {
                int recipients = 0, free = 0;
                for (int e = 0; e < header[H_EVENT_COUNT]; ++e) {
                    const int *packet = events + e * EVENT_WORDS;
                    recipients += packet[E_KIND] == EV_ATTACK_DECLARED &&
                                  packet[E_GROUP] == event[E_GROUP] &&
                                  packet[E_DEFENDER_KIND] == DEFENDER_PLAYER &&
                                  packet[E_DEFENDER] == event[E_DEFENDER];
                }
                for (int fx = 0; fx < EFFECTS; ++fx) {
                    free += !effects[fx * EFFECT_WORDS + FX_ACTIVE];
                }
                if (recipients * __popc(attack_mask) > free) {
                    fail(header, ERR_CAPACITY);
                }
            }
            __syncwarp();
            if (header[H_MODE] == M_ERROR) {
                continue;
            }
            if (match) {
                // Consume only after every match/queue preflight succeeded.
                // Resolution, countering and control changes do not refund it.
                if (subscription[SUB_SOURCE_BINDING] == BIND_DELAYED_NEXT_SPELL ||
                    subscription[SUB_SOURCE_BINDING] == BIND_DELAYED_NEXT_END) {
                    int *delayed = subscriptions + index * SUB_WORDS;
                    delayed[SUB_ENABLED] = delayed[SUB_ACTIVE] = 0;
                }
                if (subscription[SUB_TURN_LIMIT]) {
                    int *history = subscriptions + index * SUB_WORDS;
                    history[SUB_USED_TURN] = header[H_TURN];
                    history[SUB_USED_INCARNATION] = source.incarnation;
                }
                int *item = pending + destination * FRAME_WORDS;
                for (int word = FR_TARGET_SET_TYPES; word < FRAME_WORDS; ++word) {
                    item[word] = 0;
                }
                item[FR_TARGET_SET_TYPES] = subscription[SUB_TARGET_SET_TYPES];
                item[FR_LIBRARY_PLACEMENT_RESULT] = 0;
                item[FR_GROUPED_DISCARD_FIRST_SLOT] = 0;
                item[FR_GROUPED_DISCARD_FIRST_INCARNATION] = 0;
                item[FR_EFFECT_DISCARD_NONLAND_COUNT] = 0;
                item[FR_TARGET_GROUP_LIMIT] = 0;
                item[FR_EVENT_DAMAGE_AMOUNT] =
                    subscription[SUB_PREDICATE] == PRED_SOURCE_RECEIVES_DAMAGE_GROUP
                        ? (int)received_damage + 1
                        : 0;
                item[FR_VALID] = 1;
                item[FR_INSTANCE] = instance + rank;
                item[FR_SOURCE] = source.slot;
                item[FR_INCARNATION] = source.incarnation;
                item[FR_CONTROLLER] = source.controller;
                item[FR_ABILITY] = subscription[SUB_ABILITY];
                item[FR_PROGRAM] = subscription[SUB_PROGRAM];
                item[FR_MODAL_PARENT] = subscription[SUB_MODAL_PARENT];
                item[FR_EVENT_SUBJECT] = event[E_SUBJECT];
                item[FR_EVENT_SUBJECT_INCARNATION] = event[E_INCARNATION];
                if (subscription[SUB_SOURCE_BINDING] == BIND_DELAYED_NEXT_END) {
                    item[FR_EVENT_SUBJECT] = subscription[SUB_STATIC_VALUE];
                    item[FR_EVENT_SUBJECT_INCARNATION] = subscription[SUB_PREDICATE_VALUE];
                }
                item[FR_EVENT_GROUP] = event[E_GROUP];
                item[FR_CONDITION] = subscription[SUB_CONDITION];
                item[FR_CONDITION_MIN] = subscription[SUB_CONDITION_MIN];
                item[FR_TARGET_FILTER] = subscription[SUB_TARGET_FILTER];
                item[FR_TARGET] = 0;
                item[FR_TARGET_INCARNATION] = 0;
                item[FR_SECONDARY_TARGET_FILTER] = subscription[SUB_SECONDARY_TARGET_FILTER];
                item[FR_SECONDARY_TARGET] = 0;
                item[FR_SECONDARY_TARGET_INCARNATION] = 0;
                item[FR_SPELL] = 0;
                item[FR_ABILITY_KIND] = STACK_ABILITY_KIND_TRIGGERED;
                item[FR_COPY_TARGET_ELIGIBLE] = 0;
                item[FR_REPLICATE_COUNT] = 0;
                item[FR_CHOSEN_X] = event[E_KIND] == EV_ZONE_CHANGED &&
                                            event[E_TO_ZONE] == Z_BATTLEFIELD &&
                                            source.slot == event[E_SUBJECT]
                                        ? event[ZONE_EVENT_X]
                                        : 0;
                if (replicate) {
                    int original =
                        stack_instance_index(stack, header[H_STACK_COUNT], event[E_STACK_INSTANCE]);
                    item[FR_REPLICATE_COUNT] = stack[original * FRAME_WORDS + FR_REPLICATE_COUNT];
                }
                item[FR_RELATED_STACK_INSTANCE] = event[E_STACK_INSTANCE];
                if (copying) {
                    capture_spell_copy_snapshot(
                        actions, copy_snapshot, item[FR_INSTANCE], event[E_STACK_INSTANCE]);
                }
            }
            __syncwarp();
            if (lane == 0) {
                if (attack_mask) {
                    int next = 0;
                    for (int bit = 0; bit < 32; ++bit) {
                        if (!(attack_mask & (1U << bit))) {
                            continue;
                        }
                        int owner = instance + __popc(mask & ((1U << bit) - 1U));
                        for (int e = 0; e < header[H_EVENT_COUNT]; ++e) {
                            const int *packet = events + e * EVENT_WORDS;
                            if (packet[E_KIND] != EV_ATTACK_DECLARED ||
                                packet[E_GROUP] != event[E_GROUP] ||
                                packet[E_DEFENDER_KIND] != DEFENDER_PLAYER ||
                                packet[E_DEFENDER] != event[E_DEFENDER]) {
                                continue;
                            }
                            while (effects[next * EFFECT_WORDS + FX_ACTIVE]) {
                                ++next;
                            }
                            int *receipt = effects + next++ * EFFECT_WORDS;
                            for (int word = 0; word < EFFECT_WORDS; ++word) {
                                receipt[word] = 0;
                            }
                            receipt[FX_ACTIVE] = 1;
                            receipt[FX_KIND] = FX_KIND_PENDING_ATTACK_RECIPIENT;
                            receipt[FX_TARGET] = packet[E_SUBJECT];
                            receipt[FX_INCARNATION] = packet[E_INCARNATION];
                            receipt[FX_POWER] = owner;
                        }
                    }
                }
                header[H_PENDING_COUNT] += count;
                header[H_NEXT_INSTANCE] += count;
                int logged = 0;
                for (int n = 0; n < QUEUE && logged < count; ++n) {
                    int *item = pending + n * FRAME_WORDS;
                    if (item[FR_VALID] && item[FR_INSTANCE] >= instance &&
                        item[FR_INSTANCE] < instance + count) {
                        trace(header, logs, T_TRIGGER, item[FR_SOURCE], item[FR_INCARNATION],
                            item[FR_INSTANCE], item[FR_ABILITY], item[FR_EVENT_SUBJECT],
                            item[FR_EVENT_GROUP], tracing);
                        ++logged;
                    }
                }
                header[H_SCAN] += 32;
                if (header[H_SCAN] >= header[H_SUBSCRIPTION_COUNT]) {
                    header[H_SCAN] = 0;
                    if (++header[H_EVENT] >= header[H_EVENT_COUNT] && header[H_MODE] != M_ERROR) {
                        finish_event_group(header, objects, subscriptions, pending, stack, slots,
                            logs, tracing, actions);
                    }
                }
            }
        } else if (mode == M_LOOK_CHOICE) {
            if (header[H_COMMAND] >= header[H_COMMAND_COUNT]) {
                break;
            }
            if (lane == 0) {
                EffectState effect = {header, objects, events, stack, mana, stats, effects,
                    look_history, slots, logs, bool(tracing), &actions, pending};
                apply_look_choice(effect, commands + header[H_COMMAND] * COMMAND_WORDS);
            }
        } else if (mode == M_RESOLVE || mode == M_EFFECT_DRAW || mode == M_LOOK_OBSERVATION ||
                   mode == M_PUBLIC_MOVE_OBSERVATION || mode == M_SEARCH_OBSERVATION) {
            if (mode == M_LOOK_OBSERVATION &&
                header[H_LOOK_OBSERVATION_INDEX] >= header[H_LOOK_OBSERVATION_COUNT]) {
                break;
            }
            if (mode == M_SEARCH_OBSERVATION &&
                header[H_SEARCH_OBSERVATION_INDEX] >= header[H_SEARCH_OBSERVATION_COUNT]) {
                break;
            }
            if (lane == 0) {
                execute_instruction(header, objects, events, pending, stack, mana, stats, effects,
                    look_history, programs, program_count, slots, logs, tracing, actions);
            }
            __syncwarp();
            if (header[H_MODE] == M_EFFECT_DRAW || header[H_MODE] == M_PUBLIC_MOVE_OBSERVATION ||
                header[H_MODE] == M_SEARCH_OBSERVATION) {
                break;
            }
        } else if (mode == M_STABILIZE) {
            if (lane == 0) {
                stabilize(header, objects, subscriptions, events, pending, stack, mana, stats,
                    effects, look_history, target_options, combat, slots, logs, tracing,
                    source_info, actions.look_known, turn_objects, actions.restricted_mana,
                    actions);
            }
        } else if (mode == M_CLEANUP) {
            if (lane == 0) {
                cleanup(header, objects, effects, slots, logs, tracing, subscriptions);
            }
        } else {
            if (header[H_COMMAND] >= header[H_COMMAND_COUNT]) {
                break; // Only this game waits. Other warps continue.
            }
            if (lane == 0) {
                apply_command(header, objects, subscriptions, events, pending, stack, mana,
                    look_history, target_options, stats, effects, combat, declarations, selections,
                    selection_capacity, commands, moves, move_capacity, slots, logs, tracing,
                    actions, announcements, payments, payment_capacity, action_observations);
            }
            __syncwarp();
            if (header[H_MODE] == M_ACTION_OBSERVATION) {
                break;
            }
        }
        if (lane == 0) {
            ++header[H_STEPS];
        }
    }
    __syncwarp();
    if (lane == 0) {
        if (header[H_MODE] == M_ERROR || header[H_MODE] == M_FINISHED) {
            clear_entry_transaction_scratch(actions, 0);
            for (int index = 0; index < header[H_STACK_COUNT]; ++index) {
                const int *frame = stack + index * FRAME_WORDS;
                if (frame[FR_VALID]) {
                    clear_card_copy_session(header, frame[FR_INSTANCE]);
                }
            }
        }
        // CR 613: continuous characteristics already apply while resolution
        // waits for information or a choice. Publish that view without running
        // state-based actions, placing pending triggers or offering priority.
        const int published_mode = header[H_MODE];
        const bool resolution_wait =
            published_mode == M_LOOK_OBSERVATION || published_mode == M_LOOK_CHOICE ||
            published_mode == M_EFFECT_DRAW || published_mode == M_PUBLIC_MOVE_OBSERVATION ||
            published_mode == M_SEARCH_OBSERVATION || published_mode == M_UNLESS_PAYMENT ||
            published_mode == M_OBJECT_CHOICE || published_mode == M_CHANCE_OBSERVATION;
        if (header[H_STACK_COUNT] > 0 && resolution_wait &&
            !recalculate_stats(header, objects, stats, effects, slots, subscriptions, false,
                {source_info.definitions, source_info.definition_count})) {
            return;
        }
        refresh_permissions(
            effects, header, objects, stats, stack, subscriptions, permissions, slots);
    }
}

#include "policy_combat_query.cuh"
#include "policy_cleanup_query.cuh"
#include "policy_damage_info.cuh"
#include "policy_damage_query.cuh"

#include "announcement_query_api.cuh"
#include "spell_declaration_profiles.cuh"
#include "spell_cost_queries.cuh"
#include "spell_cost_route_queries.cuh"
#include "spell_cost_emission.cuh"
#include "resolution_cast_queries.cuh"
#include "funding_demand.cuh"
#include "resolution_payment_queries.cuh"
#include "resolution_nonmana_queries.cuh"
#include "announcement_query.cuh"
#include "spell_declarations.cuh"
#include "initial_shuffle.cuh"
#include "policy_order_query.cuh"

#include "trigger_modes.cuh"

#include "policy_look_query.cuh"

#include "policy_outside_query.cuh"
#include "policy_scalar_query.cuh"
#include "policy_type_query.cuh"
