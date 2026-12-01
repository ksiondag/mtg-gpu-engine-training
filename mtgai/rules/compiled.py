"""Generate direct CUDA control flow for the current finite effect programs.

The integer programs remain the common representation. This backend specializes
opcodes and operands at source-generation time; the device selects an entry or
continuation once, then calls the same rule services as the interpreter. It does
not fetch instructions, dispatch opcodes, or yield between ordinary operations.

This bounded experiment supports acyclic programs. A future looping construct
needs an explicit work/suspension contract rather than an unbounded device loop.
"""

from mtgai.rules.schema import OP, F

EXECUTOR_IMPORTS = """

__device__ bool effect_return_surveilled_cards(const EffectState &state, int excluded_types);
__device__ bool effect_add_restricted_mana(const EffectState &state, int color, int amount, int restriction);
__device__ bool effect_target_chosen_x_counter(const EffectState &state, int field);
__device__ bool effect_create_cast_emblem(const EffectState &state, int program, int ability, int target_filter);"""

SIGNATURE = """
__device__ bool effect_read_greatest_controlled_creature_power(const EffectState &state);
__device__ bool effect_lose_controller_drawn_life(const EffectState &state);
__device__ bool effect_modify_all_creatures(const EffectState &state, int power, int toughness);

__device__ bool effect_grant_mountain_tap_red_mana(const EffectState &state, int ability);
__device__ bool effect_grant_next_spell_uncounterable(const EffectState &state);

__device__ void execute_instruction(int *header, int *objects, int *events, int *pending,
    int *stack, int *mana, int *stats, int *effects, const int *look_history, const int *programs,
    int program_count, int slots, int *logs, bool tracing, const ActionState &actions) {"""


def validate(programs):
    """Reject malformed control flow before emitting a potentially nonyielding path."""
    rows = tuple(tuple(row) for row in programs)
    if not rows:
        raise ValueError("At least one effect instruction is required")
    for pc, row in enumerate(rows):
        if len(row) != 3 or any(type(word) is not int for word in row):
            raise ValueError("Effect instructions require three integer words")
        if any(word < -(2**31) or word >= 2**31 for word in row):
            raise ValueError("Effect words must fit signed int32")
        opcode, first, second = row
        if opcode not in OP.values():
            raise ValueError(f"Unsupported effect opcode at {pc}: {opcode}")
        if opcode == OP["ADD_MANA"] and second < 0:
            raise ValueError("Fixed mana amount must be nonnegative")
        if opcode in (OP["QUEUE_REFLEXIVE"], OP["QUEUE_DISCARD_REFLEXIVE"]) and (
            first < 0 or first >= len(rows) or rows[first][0] != OP["REFLEXIVE_ENTRY"]
        ):
            raise ValueError(f"Reflexive child has no entry declaration at {pc}")
        successors = (
            ()
            if opcode == OP["END"]
            else (first, second)
            if opcode == OP["BRANCH"]
            else (pc + 1,)
        )
        if any(target < 0 or target >= len(rows) for target in successors):
            raise ValueError(f"Effect control flow leaves the program table at {pc}")
    visited = set()
    active = set()

    def visit(pc):
        if pc in active:
            raise ValueError("Compiled effect programs must be acyclic")
        if pc in visited:
            return
        active.add(pc)
        opcode, first, second = rows[pc]
        if opcode == OP["BRANCH"]:
            visit(first)
            visit(second)
        elif opcode != OP["END"]:
            visit(pc + 1)
        active.remove(pc)
        visited.add(pc)

    for pc in range(len(rows)):
        visit(pc)
    return rows


def _operation(opcode, first, second):
    calls = {
        OP["REMOVE_SOURCE_TIME_COUNTER"]: "effect_remove_source_time_counter(state)",
        OP[
            "PROLIFERATE_CONTROLLED_PLANESWALKER_TYPES"
        ]: "effect_proliferate_controlled_planeswalker_types(state)",
        OP["SELECT_TARGET_ROLE"]: f"effect_select_target_role(state, {first})",
        OP["COPY_TARGET_TOKEN"]: "effect_copy_target_token(state)",
        OP["UNTAP_CONTROLLER_TYPES"]: f"effect_untap_controller_types(state, {first})",
        OP[
            "GRANT_LAND_MANA_UNTIL_EXILE_CAST"
        ]: f"effect_grant_land_mana_until_exile_cast(state, {first})",
        OP[
            "COUNTER_UNLESS_SACRIFICE"
        ]: f"effect_counter_unless_sacrifice(state, {first})",
        OP[
            "GRANT_TARGET_DIES_EXILE_THIS_TURN"
        ]: "effect_grant_target_dies_exile_this_turn(state)",
        OP[
            "GRANT_MOUNTAIN_TAP_RED_MANA"
        ]: f"effect_grant_mountain_tap_red_mana(state, {first})",
        OP[
            "GRANT_TARGET_MANA_COST_FLASHBACK"
        ]: "effect_grant_target_mana_cost_flashback(state)",
        OP[
            "GRANT_NEXT_SPELL_UNCOUNTERABLE"
        ]: "effect_grant_next_spell_uncounterable(state)",
        OP[
            "RETURN_SURVEILLED_MANA_VALUE"
        ]: f"effect_return_surveilled_mana_value(state, {first})",
        OP[
            "RETURN_SURVEILLED_CARDS"
        ]: f"effect_return_surveilled_cards(state, {first})",
        OP[
            "ADD_NONCREATURE_SPELL_MANA"
        ]: f"effect_add_restricted_mana(state, {first}, {second}, MR_NONCREATURE_SPELL)",
        OP[
            "ADD_TARGET_CHOSEN_X_COUNTER"
        ]: f"effect_target_chosen_x_counter(state, {first})",
        OP[
            "CREATE_CAST_EMBLEM"
        ]: f"effect_create_cast_emblem(state, {first}, {second}, TARGET_FILTER_NONE)",
        OP[
            "CREATE_CREATURE_BOOST_EMBLEM"
        ]: f"effect_create_creature_boost_emblem(state, {first}, {second})",
        OP["EXILE_TOP_OPTIONAL_CAST"]: "effect_exile_top_optional_cast(state)",
        OP["EXILE_COPY_TARGET_SET"]: "effect_exile_copy_target_set(state)",
        OP[
            "CAST_CARD_COPIES_BUDGET"
        ]: f"effect_cast_card_copies_budget(state, {first})",
        OP[
            "CREATE_CAST_DAMAGE_EMBLEM"
        ]: f"effect_create_cast_damage_emblem(state, {first}, {second})",
        OP[
            "EXILE_TOP_PLAY_THROUGH_NEXT_TURN"
        ]: "effect_exile_top_play_through_next_turn(state)",
        OP[
            "COPY_TARGET_PLAYER_CREATURES"
        ]: f"effect_copy_target_player_creatures(state, {first}, {second})",
        OP["COPY_SOURCE_TOKEN"]: "effect_copy_source_token(state)",
        OP[
            "COPY_SOURCE_TARGET_UNTIL_END"
        ]: "effect_copy_source_target_until_end(state)",
        OP[
            "GRANT_CONTROLLER_LEGEND_EXEMPT"
        ]: "effect_grant_controller_legend_exempt(state)",
        OP["EXILE_DELAYED_TOKEN"]: "effect_exile_delayed_token(state)",
        OP[
            "COPY_SOURCE_TOKEN_DELAYED"
        ]: f"effect_copy_source_token_delayed(state, {first}, {second})",
        OP[
            "PAY_SOURCE_COUNTER_OTHER_CREATURES"
        ]: f"effect_pay_source_counter_other_creatures(state, {first}, {second})",
        OP[
            "MAY_PAY_SOURCE_COUNTER"
        ]: f"effect_may_pay_source_counter(state, {first}, {second})",
        OP["MAY"]: "effect_may(state)",
        OP[
            "MAY_REVEAL_OUTSIDE_DISTINCT_PAIR"
        ]: "effect_may_reveal_outside_distinct_pair(state)",
        OP[
            "REVEAL_OUTSIDE_DISTINCT_PAIR"
        ]: "effect_reveal_outside_distinct_pair(state)",
        OP[
            "OPPONENT_CHOOSE_REVEALED_TO_HAND"
        ]: "effect_opponent_choose_revealed_to_hand(state)",
        OP["MAY_PLAYER_APNAP"]: f"effect_may_player_apnap(state, {first}, {second})",
        OP["DISCARD_CONTROLLER_HAND"]: "effect_discard_controller_hand(state)",
        OP[
            "DISCARD_CHOSEN_HANDS"
        ]: f"effect_discard_chosen_hands(state, {first}, {second})",
        OP[
            "DRAW_CHOSEN_PLAYER_APNAP"
        ]: f"effect_draw_chosen_player_apnap(state, {first}, {second})",
        OP[
            "READ_CONTROLLER_DISCARD_HISTORY"
        ]: "effect_read_controller_discard_history(state)",
        OP[
            "ADD_EVENT_SUBJECT_COUNTER_VALUE"
        ]: f"effect_event_subject_counter_value(state, {first})",
        OP["PAY_CONTROLLER_LIFE"]: "effect_pay_controller_life(state)",
        OP["DRAW_CONTROLLER_VALUE"]: "effect_draw_controller_value(state)",
        OP[
            "READ_TARGET_PLAYER_LIBRARY_GRAVEYARD_HISTORY"
        ]: "effect_read_target_player_library_graveyard_history(state)",
        OP[
            "READ_CONTROLLED_OTHER_TYPES_COLORS"
        ]: f"effect_read_controlled_other_types_colors(state, {first})",
        OP[
            "READ_GREATEST_CONTROLLED_CREATURE_POWER"
        ]: "effect_read_greatest_controlled_creature_power(state)",
        OP["LOSE_CONTROLLER_DRAWN_LIFE"]: "effect_lose_controller_drawn_life(state)",
        OP[
            "MODIFY_ALL_CREATURES"
        ]: f"effect_modify_all_creatures(state, {first}, {second})",
        OP[
            "SHUFFLE_TARGET_OWNER_LIBRARY"
        ]: "effect_shuffle_target_owner_library(state)",
        OP[
            "REGISTER_NEXT_SPELL_COPY"
        ]: f"effect_register_next_spell_copy(state, {first}, {second})",
        OP[
            "REGISTER_SOURCE_COMBAT_DRAW"
        ]: f"effect_register_source_combat_draw(state, {first}, {second})",
        OP["COUNT_CONTROLLER_ISLANDS"]: "effect_count_controller_islands(state)",
        OP["COUNT_CONTROLLER_TYPE"]: f"effect_count_controller_type(state, {first})",
        OP["CHOOSE_CREATURE_TYPE"]: "effect_choose_creature_type(state)",
        OP[
            "DESTROY_EXCEPT_CHOSEN_CREATURE_TYPE"
        ]: "effect_destroy_except_chosen_creature_type(state)",
        OP[
            "COUNT_CONTROLLER_ZONE_CARDS"
        ]: f"effect_count_controller_zone_cards(state, {first}, {second})",
        OP[
            "DESTROY_MATCHING_PERMANENTS"
        ]: f"effect_destroy_matching_permanents(state, {first}, {second})",
        OP["MODIFY_TARGET_VALUE"]: f"effect_modify_target_value(state, {first})",
        OP["MODIFY_SOURCE_VALUE"]: f"effect_modify_source_value(state, {first})",
        OP[
            "MODIFY_CONTROLLER_CREATURES_VALUE"
        ]: f"effect_modify_controller_creatures_value(state, {first}, {second})",
        OP[
            "REGISTER_OPPONENT_ATTACK_GRANT"
        ]: f"effect_register_opponent_attack_grant(state, {first}, {second})",
        OP[
            "GRANT_ATTACK_COHORT"
        ]: f"effect_grant_attack_cohort(state, {first}, {second})",
        OP[
            "READ_CONTROLLER_GRAVEYARD_MAX_MANA_VALUE"
        ]: "effect_read_controller_graveyard_max_mana_value(state)",
        OP["ADD_TARGET_COUNTER_VALUE"]: f"effect_target_counter_value(state, {first})",
        OP["MODIFY_SOURCE_ENTRY_POWER"]: "effect_modify_source_entry_power(state)",
        OP[
            "REGISTER_ATTACK_DEFENSE"
        ]: f"effect_register_attack_defense(state, {first}, {second})",
        OP[
            "MODIFY_EVENT_SUBJECT"
        ]: f"effect_modify_event_subject(state, {first}, {second})",
        OP[
            "EXILE_OPPONENT_LIBRARIES_EXCEPT_BOTTOM"
        ]: "effect_exile_opponent_libraries_except_bottom(state)",
        OP["COPY_EVENT_SPELL"]: f"effect_copy_event_spell(state, {first})",
        OP[
            "READ_TARGET_TRAITS"
        ]: f"effect_read_target_traits(state, {first}, {second})",
        OP["CAPTURE_TARGET"]: f"capture_target_information(state, {first}, {second})",
        OP[
            "READ_SNAPSHOT_TRAITS"
        ]: f"effect_read_snapshot_traits(state, {first}, {second})",
        OP["READ_SNAPSHOT_ATTACKING"]: "effect_read_attacking(state)",
        OP["COUNT_CONTROLLER_CREATURES"]: "effect_count_controller_creatures(state)",
        OP["ADD_COUNTER"]: f"effect_source_counter(state, {first}, {second}, false)",
        OP["READ_COUNTER"]: f"effect_source_counter(state, {first}, {second}, true)",
        OP["ADD_MANA"]: f"effect_add_mana(state, {first})",
        OP["READ_ENTRY_SUBJECT_MOUNTAIN"]: "effect_read_entry_subject_mountain(state)",
        OP["MAY_RETURN_MILLED_PERMANENT"]: "effect_may_return_milled_permanent(state)",
        OP[
            "READ_CONTROLLER_ZONE_THRESHOLD"
        ]: f"effect_read_controller_zone_threshold(state, {first}, {second})",
        OP["READ_LOOK_HISTORY"]: "effect_read_look_history(state)",
        OP["READ_CAST_ORIGIN"]: f"effect_read_cast_origin(state, {first})",
        OP[
            "READ_CONTROLLER_LIBRARY_EMPTY"
        ]: "effect_read_controller_library_empty(state)",
        OP["ADD_TARGET_COUNTER"]: f"effect_target_counter(state, {first}, {second})",
        OP[
            "ADD_OTHER_CONTROLLED_TOKEN_TYPE_COUNTERS"
        ]: f"effect_other_controlled_token_type_counters(state, {first}, {second})",
        OP[
            "ADD_TARGET_ROLE_PLUS_COUNTER"
        ]: f"effect_target_role_plus_counter(state, {first}, {second})",
        OP[
            "ADD_TARGET_PLAYER_CREATURE_COUNTERS"
        ]: f"effect_target_player_creature_counters(state, {first}, {second})",
        OP[
            "ADD_CONTROLLER_CREATURE_COUNTERS"
        ]: f"effect_controller_creature_counters(state, {first}, {second})",
        OP[
            "ADD_CONTROLLER_CREATURE_COUNTERS_VALUE"
        ]: f"effect_controller_creature_counters(state, {first}, header[H_VALUE])",
        OP[
            "ADD_CONTROLLER_SUBTYPE_COUNTERS"
        ]: f"effect_controller_subtype_counters(state, {first}, {second})",
        OP[
            "ADD_COUNTERED_CONTROLLER_CREATURE_COUNTERS"
        ]: f"effect_controller_creature_counters(state, F_COUNTERS, {second}, {first})",
        OP[
            "ADD_TARGET_GROUP_COUNTER"
        ]: f"effect_target_group_counter(state, {first}, {second})",
        OP[
            "MODIFY_CONTROLLER_CREATURES"
        ]: f"effect_modify_controller_creatures(state, {first}, {second})",
        OP[
            "GRANT_CONTROLLER_CREATURES_KEYWORDS"
        ]: f"effect_grant_controller_creatures_keywords(state, {first})",
        OP[
            "MODIFY_TARGET_UNTIL_NEXT_TURN"
        ]: f"effect_modify_target_until_next_turn(state, {first}, {second})",
        OP[
            "EACH_PLAYER_SACRIFICE_TYPE"
        ]: f"effect_each_player_sacrifice_type(state, {first})",
        OP["DISCARD_OPPONENT_GROUP"]: f"effect_discard_opponent_group(state, {first})",
        OP[
            "DISCARD_NONLAND_COUNT_PREDICATE"
        ]: f"effect_discard_nonland_count_predicate(state, {first}, {second})",
        OP["MODIFY_TARGET"]: f"effect_modify_target(state, {first}, {second})",
        OP["MODIFY_SOURCE"]: f"effect_modify_source(state, {first}, {second})",
        OP["ADDITIONAL_LAND_PLAY"]: f"effect_additional_land_play(state, {first})",
        OP["SET_BASE_TARGET"]: f"effect_set_base_target(state, {first}, {second})",
        OP["TARGET_CANT_BE_BLOCKED"]: "effect_target_cant_be_blocked(state)",
        OP["GRANT_SOURCE_KEYWORDS"]: f"effect_source_keywords(state, {first})",
        OP["GRANT_SUBJECT_KEYWORDS"]: f"effect_subject_keywords(state, {first})",
        OP[
            "COUNTER_UNLESS_PAY_GENERIC"
        ]: f"effect_counter_unless_pay_generic(state, {first}, {second})",
        OP["COUNTER_UNLESS_PAY_DISCARD"]: "effect_counter_unless_pay_discard(state)",
        OP["GRANT_TARGET_KEYWORDS"]: f"effect_target_keywords(state, {first})",
    }
    return calls[opcode]


def generate(programs=None, *, starts=None):
    """Return readable CUDA, optionally specializing an explicit program tuple.

    Program addresses remain ABI-compatible, including constructed subscriptions
    that select an existing program by its start address. The PC is now a resume
    address, not an instruction-by-instruction scheduler counter. All addresses
    are valid entries so a previously accepted constructed entry is preserved.

    Virtual source names identify each named program, with unique sequential
    CUDA line locations within that program. The complete emitted source is
    retained by the existing KernelModule cache.
    This generator writes no files and launches no device work.
    """
    from mtgai.rules.card_abilities import PROGRAM_STARTS, PROGRAMS

    rows = validate(PROGRAMS if programs is None else programs)
    names = PROGRAM_STARTS if starts is None else starts
    named_entries = sorted((address, name) for name, address in names.items())
    if any(
        type(address) is not int
        or address < 0
        or address >= len(rows)
        or not name.isidentifier()
        for address, name in named_entries
    ):
        raise ValueError("Named program starts require valid addresses and identifiers")
    lines = [
        '#line 1 "rules/generated/entry.cu"',
        "// Generated from integer effect programs; no runtime opcode dispatch.",
        "__device__ bool effect_exile_top_play_through_next_turn(const EffectState &state);",
        "__device__ bool effect_damage_target_role(const EffectState &state, int amount, int role);",
        "__device__ bool effect_controller_subtype_counters(const EffectState &state, int subtype, int amount);",
        "__device__ bool effect_create_token_result(const EffectState &state, int definition);",
        "__device__ bool effect_copy_source_token(const EffectState &state);",
        "__device__ bool effect_copy_target_player_creatures(const EffectState &state, int keywords, int program);",
        "__device__ bool effect_other_controlled_token_type_counters(const EffectState &state, int type, int amount);",
        "__device__ bool effect_lose_controller_life(const EffectState &state, int amount);",
        "__device__ bool effect_grant_loyalty_instant(const EffectState &state, int subtypes);",
        "__device__ bool effect_create_token_keywords_eot(const EffectState &state, int definition, int keywords);",
        "__device__ bool effect_create_creature_boost_emblem(const EffectState &state, int ability, int amount);",
        EXECUTOR_IMPORTS + SIGNATURE,
        "    EffectState state = {header, objects, events, stack, mana, stats, effects, look_history, slots,",
        "        logs, tracing, &actions, pending};",
        f"    if (program_count != {len(rows)}) {{",
        "        fail(header, ERR_PROGRAM);",
        "        return;",
        "    }",
        "    if (!effect_begin(state, program_count)) {",
        "        return;",
        "    }",
        "    header[H_MODE] = M_RESOLVE;",
        "    switch (header[H_PC]) {",
    ]
    for pc in range(len(rows)):
        lines += [f"    case {pc}:", f"        goto effect_{pc};"]
    lines += [
        "    default:",
        "        fail(header, ERR_PROGRAM);",
        "        return;",
        "    }",
    ]
    current_name = None
    opcode_names = {value: name for name, value in OP.items()}
    for pc, (opcode, first, second) in enumerate(rows):
        preceding = [
            (address, name) for address, name in named_entries if address <= pc
        ]
        _, name = preceding[-1] if preceding else (0, "unnamed")
        if name != current_name:
            lines += [f'#line 1 "rules/generated/{name}.cu"']
            current_name = name
        lines += [f"// Instruction {pc}: {opcode_names[opcode]}", f"effect_{pc}:"]
        if opcode == OP["END"]:
            lines += ["    effect_end(state);", "    return;"]
        elif opcode == OP["WIN_CONTROLLER"]:
            lines += ["    effect_win_controller(state);", "    return;"]
        elif opcode in (
            OP["SHUFFLE_SOURCE_OWNER_LIBRARY"],
            OP["SHUFFLE_TARGET_OWNER_LIBRARY"],
        ):
            lines += [
                "    if (!"
                + (
                    "effect_shuffle_target_owner_library"
                    if opcode == OP["SHUFFLE_TARGET_OWNER_LIBRARY"]
                    else "effect_shuffle_source_owner_library"
                )
                + "(state)) {",
                "        return;",
                "    }",
                f"    header[H_PC] = {pc + 1};",
                "    if (header[H_MODE] != M_RESOLVE) {",
                "        return;",
                "    }",
                f"    goto effect_{pc + 1};",
            ]
        elif opcode == OP["BRANCH"]:
            lines += [
                "    if (header[H_VALUE]) {",
                f"        goto effect_{first};",
                "    }",
                f"    goto effect_{second};",
            ]
        elif opcode in (
            OP["ADD_TARGET_COUNTER"],
            OP["PROLIFERATE_CONTROLLED_PLANESWALKER_TYPES"],
            OP["REMOVE_SOURCE_TIME_COUNTER"],
        ) or (opcode == OP["ADD_COUNTER"] and first == F["loyalty"]):
            lines += [
                f"    if (!{_operation(opcode, first, second)}) {{",
                "        return;",
                "    }",
                f"    header[H_PC] = {pc + 1};",
                "    if (header[H_MODE] != M_RESOLVE) {",
                "        return;",
                "    }",
                f"    goto effect_{pc + 1};",
            ]
        elif opcode in (
            OP["COPY_SOURCE_TOKEN_DELAYED"],
            OP["EXILE_DELAYED_TOKEN"],
            OP["COPY_SOURCE_TOKEN"],
            OP["COPY_TARGET_TOKEN"],
            OP["COPY_TARGET_PLAYER_CREATURES"],
            OP["ENTER_PERMANENT"],
            OP["MOVE_SOURCE"],
            OP["RETURN_SOURCE_WITH_FINALITY"],
            OP["RETURN_TARGET_TAPPED"],
            OP["EXILE_TARGET_CARD_RECEIPT"],
            OP["RETURN_MOVED_CARD"],
            OP["RETURN_MOVED_CARD_TAPPED_NEXT_END"],
            OP["RETURN_GRAVEYARD_WITH_COUNTERS"],
        ):
            operation = (
                _operation(opcode, first, second)
                if opcode
                in (OP["COPY_SOURCE_TOKEN_DELAYED"], OP["EXILE_DELAYED_TOKEN"])
                else "effect_copy_target_token(state)"
                if opcode == OP["COPY_TARGET_TOKEN"]
                else "effect_copy_source_token(state)"
                if opcode == OP["COPY_SOURCE_TOKEN"]
                else f"effect_copy_target_player_creatures(state, {first}, {second})"
                if opcode == OP["COPY_TARGET_PLAYER_CREATURES"]
                else f"effect_return_graveyard_with_counters(state, {first}, {second})"
                if opcode == OP["RETURN_GRAVEYARD_WITH_COUNTERS"]
                else f"effect_return_moved_card_tapped_next_end(state, {first}, {second})"
                if opcode == OP["RETURN_MOVED_CARD_TAPPED_NEXT_END"]
                else f"effect_exile_target_card_receipt(state, {first})"
                if opcode == OP["EXILE_TARGET_CARD_RECEIPT"]
                else "effect_return_moved_card(state)"
                if opcode == OP["RETURN_MOVED_CARD"]
                else "effect_return_target_tapped(state)"
                if opcode == OP["RETURN_TARGET_TAPPED"]
                else "effect_enter_permanent(state)"
                if opcode == OP["ENTER_PERMANENT"]
                else (
                    f"effect_move_source(state, Z_GRAVEYARD, Z_BATTLEFIELD, {first})"
                    if opcode == OP["RETURN_SOURCE_WITH_FINALITY"]
                    else f"effect_move_source(state, {first}, {second})"
                )
            )
            lines += [
                f"    header[H_PC] = {pc};",
                f"    if (!{operation}) {{",
                "        return;",
                "    }",
                "    // Entry choices retain this instruction until entry commits.",
                f"    header[H_PC] = {pc + 1};",
                "    if (header[H_MODE] != M_RESOLVE) {",
                "        return;",
                "    }",
                f"    goto effect_{pc + 1};",
            ]
        elif opcode == OP["ADD_CREATED_TOKEN_ZONE_COUNTERS"]:
            lines += [
                f"    if (!effect_created_token_zone_counters(state, {first}, {second})) {{",
                "        return;",
                "    }",
                f"    goto effect_{pc + 1};",
            ]
        elif opcode in (
            OP["UNTAP_CONTROLLER_TYPES"],
            OP["GRANT_LAND_MANA_UNTIL_EXILE_CAST"],
            OP["SACRIFICE_SOURCE"],
            OP["UNTAP_TARGET"],
            OP["UNTAP_TARGET_ROLE"],
            OP["UNTAP_SOURCE"],
            OP["UNTAP_CONTROLLER_TOKENS"],
            OP["ATTACH_SOURCE_TARGET"],
            OP["MOVE_TARGET"],
            OP["EXILE_TARGET_UNTIL_SOURCE_LEAVES"],
            OP["MOVE_MATCHING_PERMANENTS"],
            OP["DESTROY_MATCHING_PERMANENTS"],
            OP["DESTROY_EXCEPT_CHOSEN_CREATURE_TYPE"],
            OP["DESTROY_TARGET"],
            OP["DAMAGE_OPPONENT"],
            OP["DAMAGE_EVENT_SUBJECT_CONTROLLER"],
            OP["DAMAGE_EVENT_SUBJECT_OPPONENTS"],
            OP["PREPARE_CONTROLLER_CREATURES"],
            OP["PREPARE_TARGET"],
            OP["DAMAGE_TARGET"],
            OP["DAMAGE_TARGET_CHOSEN_X"],
            OP["DAMAGE_TARGET_RESULT"],
            OP["DAMAGE_OPPOSING_CREATURES_PLANESWALKERS"],
            OP["DAMAGE_CREATURES_EXCEPT_CONTROLLER_TOKENS"],
            OP["DAMAGE_TOP_PLACEMENT_OWNER"],
            OP["FIGHT_SOURCE_TARGET"],
            OP["FIGHT_TARGETS"],
            OP["SELECTED_PERMANENT_DAMAGE"],
            OP["DAMAGE_EACH_PLAYER"],
            OP["ADD_CONTROLLER_PLANESWALKER_COUNTERS"],
            OP["GAIN_CONTROLLER"],
            OP["LOSE_TARGET_PLAYER_LIFE"],
            OP["LOSE_CONTROLLER_LIFE"],
            OP["GRANT_LOYALTY_INSTANT"],
            OP["CREATE_TOKENS"],
            OP["CREATE_TOKENS_DYNAMIC"],
            OP["CREATE_OPPONENT_TOKENS"],
            OP["CREATE_TOKEN_RESULT"],
            OP["CREATE_TOKEN_COHORT"],
            OP["CREATE_TOKEN_KEYWORDS_EOT"],
            OP["CREATE_TAPPED_TOKENS"],
            OP["PREPARE_SOURCE"],
            OP["COPY_SOURCE_COUNTERS_TARGET"],
        ):
            operation = {
                OP[
                    "UNTAP_CONTROLLER_TYPES"
                ]: f"effect_untap_controller_types(state, {first})",
                OP[
                    "GRANT_LAND_MANA_UNTIL_EXILE_CAST"
                ]: f"effect_grant_land_mana_until_exile_cast(state, {first})",
                OP["SACRIFICE_SOURCE"]: "effect_sacrifice_source(state)",
                OP["UNTAP_TARGET_ROLE"]: f"effect_untap_target_role(state, {first})",
                OP["UNTAP_TARGET"]: f"effect_untap_target(state, {first}, {second})",
                OP["UNTAP_SOURCE"]: "effect_untap_source(state)",
                OP["UNTAP_CONTROLLER_TOKENS"]: "effect_untap_controller_tokens(state)",
                OP["ATTACH_SOURCE_TARGET"]: "effect_attach_source_target(state)",
                OP["MOVE_TARGET"]: f"effect_move_target(state, {first}, {second})",
                OP[
                    "EXILE_TARGET_UNTIL_SOURCE_LEAVES"
                ]: "effect_exile_target_until_source_leaves(state)",
                OP[
                    "MOVE_MATCHING_PERMANENTS"
                ]: f"effect_move_matching_permanents(state, {first}, {second})",
                OP[
                    "DESTROY_MATCHING_PERMANENTS"
                ]: f"effect_destroy_matching_permanents(state, {first}, {second})",
                OP[
                    "DESTROY_EXCEPT_CHOSEN_CREATURE_TYPE"
                ]: "effect_destroy_except_chosen_creature_type(state)",
                OP["DESTROY_TARGET"]: f"effect_destroy_target(state, {first})",
                OP[
                    "DAMAGE_TARGET_RESULT"
                ]: f"effect_damage_target_result(state, {first})",
                OP["DAMAGE_OPPONENT"]: f"effect_damage_opponent(state, {first})",
                OP[
                    "DAMAGE_EVENT_SUBJECT_OPPONENTS"
                ]: f"effect_damage_event_subject_opponents(state, {first})",
                OP[
                    "DAMAGE_EVENT_SUBJECT_CONTROLLER"
                ]: f"effect_damage_event_subject_controller(state, {first})",
                OP[
                    "PREPARE_CONTROLLER_CREATURES"
                ]: "effect_prepare_controller_creatures(state)",
                OP[
                    "DAMAGE_TARGET"
                ]: f"effect_damage_target_role(state, {first}, {second})",
                OP[
                    "DAMAGE_TARGET_CHOSEN_X"
                ]: f"effect_damage_target_chosen_x(state, {first})",
                OP[
                    "DAMAGE_OPPOSING_CREATURES_PLANESWALKERS"
                ]: f"effect_damage_opposing_creatures_planeswalkers(state, {first})",
                OP[
                    "DAMAGE_CREATURES_EXCEPT_CONTROLLER_TOKENS"
                ]: f"effect_damage_creatures_except_controller_tokens(state, {first})",
                OP[
                    "DAMAGE_TOP_PLACEMENT_OWNER"
                ]: f"effect_damage_top_placement_owner(state, {first})",
                OP["FIGHT_SOURCE_TARGET"]: "effect_fight_source_target(state)",
                OP["FIGHT_TARGETS"]: "effect_fight_targets(state)",
                OP[
                    "SELECTED_PERMANENT_DAMAGE"
                ]: f"effect_selected_permanent_damage(state, {first}, {second})",
                OP["DAMAGE_EACH_PLAYER"]: f"effect_damage_each_player(state, {first})",
                OP[
                    "ADD_CONTROLLER_PLANESWALKER_COUNTERS"
                ]: f"effect_controller_planeswalker_counters(state, {first}, {second})",
                OP["GAIN_CONTROLLER"]: f"effect_gain_controller(state, {first})",
                OP[
                    "LOSE_TARGET_PLAYER_LIFE"
                ]: f"effect_lose_target_player_life(state, {first})",
                OP[
                    "LOSE_CONTROLLER_LIFE"
                ]: f"effect_lose_controller_life(state, {first})",
                OP[
                    "GRANT_LOYALTY_INSTANT"
                ]: f"effect_grant_loyalty_instant(state, {first})",
                OP["CREATE_TOKENS"]: f"effect_create_tokens(state, {first}, {second})",
                OP[
                    "CREATE_TOKENS_DYNAMIC"
                ]: f"effect_create_tokens_dynamic(state, {first}, {second})",
                OP[
                    "CREATE_OPPONENT_TOKENS"
                ]: f"effect_create_opponent_tokens(state, {first}, {second})",
                OP[
                    "CREATE_TOKEN_COHORT"
                ]: f"effect_create_token_cohort(state, {first}, {second})",
                OP[
                    "CREATE_TOKEN_RESULT"
                ]: f"effect_create_token_result(state, {first})",
                OP[
                    "CREATE_TOKEN_KEYWORDS_EOT"
                ]: f"effect_create_token_keywords_eot(state, {first}, {second})",
                OP[
                    "CREATE_TAPPED_TOKENS"
                ]: f"effect_create_tapped_tokens(state, {first}, {second})",
                OP["PREPARE_TARGET"]: "effect_prepare_target(state)",
                OP[
                    "PREPARE_SOURCE"
                ]: f"effect_prepare_source(state, {first}, {second})",
                OP[
                    "COPY_SOURCE_COUNTERS_TARGET"
                ]: "effect_copy_source_counters_target(state)",
            }[opcode]
            lines += [
                "    // Save the resume address before events interrupt this effect.",
                f"    header[H_PC] = {pc + 1};",
                f"    if (!{operation}) {{",
                "        return;",
                "    }",
                "    if (header[H_MODE] != M_RESOLVE) {",
                "        return;",
                "    }",
                f"    goto effect_{pc + 1};",
            ]
        elif opcode == OP["MAY_EXILE_SELF_AND_NAMED_GRAVEYARD"]:
            lines += [
                f"    header[H_PC] = {pc};",
                f"    if (!effect_may_exile_self_and_named_graveyard(state, {first}, {second})) {{",
                "        return;",
                "    }",
                f"    header[H_PC] = {pc + 1};",
                "    if (header[H_MODE] != M_RESOLVE) {",
                "        return;",
                "    }",
                f"    goto effect_{pc + 1};",
            ]
        elif opcode == OP["MAY_SACRIFICE_CONTROLLED_TYPE"]:
            lines += [
                f"    header[H_PC] = {pc};",
                f"    if (!effect_may_sacrifice_controlled_type(state, {first}, {second})) {{",
                "        return;",
                "    }",
                f"    header[H_PC] = {pc + 1};",
                "    if (header[H_MODE] != M_RESOLVE) {",
                "        return;",
                "    }",
                f"    goto effect_{pc + 1};",
            ]
        elif opcode in (
            OP["RETURN_SURVEILLED_CARDS"],
            OP["MAY_REVEAL_OUTSIDE_DISTINCT_PAIR"],
            OP["REVEAL_OUTSIDE_DISTINCT_PAIR"],
            OP["OPPONENT_CHOOSE_REVEALED_TO_HAND"],
            OP["RETURN_SURVEILLED_MANA_VALUE"],
            OP["MAY"],
            OP["MAY_PAY_SOURCE_COUNTER"],
            OP["MAY_PLAYER_APNAP"],
            OP["DISCARD_CHOSEN_HANDS"],
            OP["DISCARD_CONTROLLER_HAND"],
            OP["EACH_PLAYER_SACRIFICE_TYPE"],
            OP["DISCARD_OPPONENT_GROUP"],
            OP["DRAW_CHOSEN_PLAYER_APNAP"],
            OP["EXILE_TOP_OPTIONAL_CAST"],
            OP["EXILE_COPY_TARGET_SET"],
            OP["CAST_CARD_COPIES_BUDGET"],
            OP["REGISTER_NEXT_SPELL_COPY"],
            OP["REGISTER_SOURCE_COMBAT_DRAW"],
            OP["COPY_EVENT_SPELL"],
            OP["COUNT_CONTROLLER_ISLANDS"],
            OP["REGISTER_ATTACK_DEFENSE"],
            OP["REGISTER_OPPONENT_ATTACK_GRANT"],
            OP["GRANT_ATTACK_COHORT"],
            OP["READ_CONTROLLER_GRAVEYARD_MAX_MANA_VALUE"],
            OP["ADD_TARGET_COUNTER_VALUE"],
            OP["MODIFY_EVENT_SUBJECT"],
            OP["EXILE_OPPONENT_LIBRARIES_EXCEPT_BOTTOM"],
            OP["EXILE_TOP_PLAY_THROUGH_NEXT_TURN"],
        ):
            lines += [
                f"    header[H_PC] = {pc};",
                f"    if (!{_operation(opcode, first, second)}) {{",
                "        return;",
                "    }",
                f"    header[H_PC] = {pc + 1};",
                "    if (header[H_MODE] != M_RESOLVE) {",
                "        return;",
                "    }",
                f"    goto effect_{pc + 1};",
            ]
        elif opcode == OP["REFLEXIVE_ENTRY"]:
            lines += [
                f"    if (!reflexive_entry(state, {first}, {second})) {{",
                "        return;",
                "    }",
                f"    goto effect_{pc + 1};",
            ]
        elif opcode == OP["DISCARD_CONTROLLER_GROUP"]:
            lines += [
                f"    header[H_PC] = {pc};",
                f"    if (!effect_discard_controller_group(state, {first})) {{",
                "        return;",
                "    }",
                f"    header[H_PC] = {pc + 1};",
                "    if (header[H_MODE] != M_RESOLVE) {",
                "        return;",
                "    }",
                f"    goto effect_{pc + 1};",
            ]
        elif opcode == OP["TAP_TARGET_GROUP"]:
            lines += [
                f"    header[H_PC] = {pc + 1};",
                "    effect_tap_target_group(state);",
                "    return;",
            ]
        elif opcode == OP["QUEUE_DISCARD_REFLEXIVE"]:
            _, ability, target_filter = rows[first]
            lines += [
                f"    if (!queue_discard_reflexive_trigger(state, {first}, {ability}, {target_filter})) {{",
                "        return;",
                "    }",
                f"    goto effect_{pc + 1};",
            ]
        elif opcode == OP["QUEUE_REFLEXIVE"]:
            _, ability, target_filter = rows[first]
            lines += [
                f"    if (!queue_reflexive_trigger(state, {first}, {ability}, {target_filter})) {{",
                "        return;",
                "    }",
                f"    goto effect_{pc + 1};",
            ]
        elif opcode == OP["REMOVE_TARGET_COUNTERS_UP_TO"]:
            lines += [
                f"    header[H_PC] = {pc};",
                f"    if (!effect_remove_target_counters_up_to(state, {first})) {{",
                "        return;",
                "    }",
                f"    header[H_PC] = {pc + 1};",
                "    if (header[H_MODE] != M_RESOLVE) {",
                "        return;",
                "    }",
                f"    goto effect_{pc + 1};",
            ]
        elif opcode in (OP["CHOOSE_SOURCE_KEYWORD"], OP["CHOOSE_CREATURE_TYPE"]):
            operation = (
                "effect_choose_creature_type(state)"
                if opcode == OP["CHOOSE_CREATURE_TYPE"]
                else f"effect_choose_source_keyword(state, {first})"
            )
            lines += [
                f"    header[H_PC] = {pc};",
                f"    if (!{operation}) {{",
                "        return;",
                "    }",
                f"    header[H_PC] = {pc + 1};",
                f"    goto effect_{pc + 1};",
            ]
        elif opcode == OP["MAY_PAY_GENERIC"]:
            lines += [
                f"    header[H_PC] = {pc};",
                f"    request_optional_mana_payment(actions, {first});",
                "    return;",
            ]
        elif opcode in (OP["COUNTER_TARGET_SPELL"], OP["RETURN_TARGET_OWNER_HAND"]):
            lines += [
                f"    header[H_PC] = {pc};",
                f"    if ({'effect_counter_target_spell' if opcode == OP['COUNTER_TARGET_SPELL'] else 'effect_return_target_owner_hand'}(state)) {{",
                f"        header[H_PC] = {pc + 1};",
                "    }",
                "    return;",
            ]
        elif opcode in (
            OP["COUNTER_UNLESS_PAY_GENERIC"],
            OP["COUNTER_UNLESS_PAY_DISCARD"],
            OP["COUNTER_UNLESS_SACRIFICE"],
        ):
            call = (
                f"effect_counter_unless_pay_generic(state, {first}, {second})"
                if opcode == OP["COUNTER_UNLESS_PAY_GENERIC"]
                else f"effect_counter_unless_sacrifice(state, {first})"
                if opcode == OP["COUNTER_UNLESS_SACRIFICE"]
                else "effect_counter_unless_pay_discard(state)"
            )
            lines += [
                f"    header[H_PC] = {pc};",
                f"    if (!{call}) {{",
                "        return;",
                "    }",
                f"    header[H_PC] = {pc + 1};",
                f"    goto effect_{pc + 1};",
            ]
        elif opcode in (
            OP["REVEAL_TARGET_HAND"],
            OP["CHOOSE_TARGET_HAND_DISCARD"],
            OP["CHOOSE_TARGET_HAND_EXILE"],
        ):
            operation = (
                "effect_reveal_target_hand"
                if opcode == OP["REVEAL_TARGET_HAND"]
                else "effect_choose_target_hand_exile"
                if opcode == OP["CHOOSE_TARGET_HAND_EXILE"]
                else "effect_choose_target_hand_discard"
            )
            arguments = "state"
            if opcode in (
                OP["CHOOSE_TARGET_HAND_DISCARD"],
                OP["CHOOSE_TARGET_HAND_EXILE"],
            ):
                arguments += f", {first}"
            lines += [
                f"    header[H_PC] = {pc};",
                f"    if ({operation}({arguments})) {{",
                f"        header[H_PC] = {pc + 1};",
                "    }",
                "    return;",
            ]
        elif opcode == OP["RANDOM_DISCARD_TARGET_CHOSEN_X"]:
            lines += [
                f"    header[H_PC] = {pc};",
                "    if (effect_random_discard_target_chosen_x(state)) {",
                f"        header[H_PC] = {pc + 1};",
                "    }",
                "    return;",
            ]
        elif opcode == OP["RANDOM_DISCARD_CONTROLLER"]:
            lines += [
                f"    header[H_PC] = {pc};",
                "    if (effect_random_discard_controller(state)) {",
                f"        header[H_PC] = {pc + 1};",
                "    }",
                "    return;",
            ]
        elif opcode == OP["DISCARD_CONTROLLER"]:
            lines += [
                f"    header[H_PC] = {pc};",
                "    if (effect_discard_controller(state)) {",
                f"        header[H_PC] = {pc + 1};",
                "    }",
                "    return;",
            ]
        elif opcode == OP["DISCARD_OPPONENT"]:
            lines += [
                f"    header[H_PC] = {pc};",
                "    if (effect_discard_opponent(state)) {",
                f"        header[H_PC] = {pc + 1};",
                "    }",
                "    return;",
            ]
        elif opcode == OP["PAY_CONTROLLER_LIFE"]:
            lines += [
                f"    header[H_PC] = {pc};",
                "    if (!effect_pay_controller_life(state)) {",
                "        return;",
                "    }",
                f"    goto effect_{pc + 1};",
            ]
        elif opcode == OP["MAY_DISCARD"]:
            lines += [
                f"    header[H_PC] = {pc};",
                "    if (effect_may_discard(state)) {",
                f"        header[H_PC] = {pc + 1};",
                "    }",
                "    return;",
            ]
        elif opcode == OP["MILL_CONTROLLER"]:
            lines += [
                f"    header[H_PC] = {pc};",
                f"    if (effect_mill_controller(state, {first}, {second})) {{",
                f"        header[H_PC] = {pc + 1};",
                "    }",
                "    return;",
            ]
        elif opcode == OP["RETURN_GRAVEYARD_NONLAND_PERMANENTS"]:
            lines += [
                f"    header[H_PC] = {pc};",
                "    if (effect_return_graveyard_nonland_permanents(state)) {",
                f"        header[H_PC] = {pc + 1};",
                "    }",
                "    return;",
            ]
        elif opcode == OP["MOVE_TARGET_OWNER_LIBRARY"]:
            lines += [
                f"    header[H_PC] = {pc};",
                "    if (effect_move_target_owner_library(state)) {",
                f"        header[H_PC] = {pc + 1};",
                "    }",
                "    return;",
            ]
        elif opcode == OP["EMPOWER_EXCESS"]:
            lines += [
                f"    header[H_PC] = {pc};",
                f"    if (effect_empower_excess(state, {first})) {{",
                f"        header[H_PC] = {pc + 1};",
                "    }",
                "    return;",
            ]
        elif opcode in (OP["EMPOWER"], OP["EMPOWER_VALUE"]):
            amount = "header[H_VALUE]" if opcode == OP["EMPOWER_VALUE"] else str(second)
            lines += [
                f"    header[H_PC] = {pc};",
                f"    if (effect_empower(state, {first}, {amount})) {{",
                f"        header[H_PC] = {pc + 1};",
                "    }",
                "    return;",
            ]
        elif opcode == OP["RETURN_EVENT_SUBJECT"]:
            lines += [
                f"    header[H_PC] = {pc};",
                "    if (effect_return_event_subject(state)) {",
                f"        header[H_PC] = {pc + 1};",
                "    }",
                "    return;",
            ]
        elif opcode == OP["SEARCH_BASIC_LAND"]:
            lines += [
                f"    header[H_PC] = {pc};",
                f"    effect_search_basic_land(state, {first}, {second});",
                "    return;",
            ]
        elif opcode == OP["REVEAL_UNTIL_PERMANENT_RANDOM_BOTTOM"]:
            lines += [
                f"    header[H_PC] = {pc};",
                "    effect_reveal_until_permanent_random_bottom(state);",
                "    return;",
            ]
        elif opcode == OP["LOOK_ONE"]:
            lines += [
                f"    header[H_PC] = {pc};",
                f"    effect_look_one(state, {first}, {second});",
                "    return;",
            ]
        elif opcode in (
            OP["DRAW_SNAPSHOT_CONTROLLER"],
            OP["DRAW_CONTROLLER"],
            OP["DRAW_TARGET_PLAYER"],
            OP["DRAW_CONTROLLER_VALUE"],
        ):
            lines += [
                f"    header[H_PC] = {pc};",
                "    if (!"
                + (
                    "effect_draw_controller_value"
                    if opcode == OP["DRAW_CONTROLLER_VALUE"]
                    else "effect_draw_controller"
                    if opcode == OP["DRAW_SNAPSHOT_CONTROLLER"]
                    else "effect_draw_target_player"
                    if opcode == OP["DRAW_TARGET_PLAYER"]
                    else "effect_draw_frame_controller"
                )
                + "(state)) {",
                "        return;",
                "    }",
                f"    header[H_PC] = {pc + 1};",
                "    if (header[H_MODE] != M_RESOLVE) {",
                "        return;",
                "    }",
                f"    goto effect_{pc + 1};",
            ]
        else:
            if opcode == OP["ADD_MANA"] and second > 0:
                lines.append(f"    header[H_VALUE] = {second};")
            lines += [
                f"    if (!{_operation(opcode, first, second)}) {{",
                "        return;",
                "    }",
                f"    goto effect_{pc + 1};",
            ]
    lines += ["}", ""]
    return "\n".join(lines)
