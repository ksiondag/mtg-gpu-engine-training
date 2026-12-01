// Whole-command eligibility for the bounded surveil constructor. Header and look
// mutations during preflight belong to query_look_choice's private copies.
enum { LOOK_QUERY_VARIANTS = 5 };

extern "C" __global__ void rules_policy_look_query(int *headers, int *objects, int *subscriptions,
    int *pending, int *stack, int *stats, int *effects, int *turn_objects, int *look_state,
    int *library_positions, int library_banks, const int *templates, int template_count,
    const int *definitions, int definition_count, const int *requirements, int program_count,
    int *source_facts, const int *colors, int color_count, const int *search_definitions,
    int search_definition_count, int *outcomes, int games, int slots) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    int *header = headers + game * HEADER_WORDS;
    int *look = look_state + game * LOOK_STATE_WORDS;
    int *out = outcomes + game * LOOK_QUERY_VARIANTS * 3;
    for (int word = 0; word < LOOK_QUERY_VARIANTS * 3; ++word) {
        out[word] = 0;
    }
    if (header[H_MODE] != M_LOOK_CHOICE || look[LS_KIND] != LOOK_SURVEIL) {
        return;
    }
    ActionState state = {};
    state.header = header;
    state.objects = objects + (long long)game * slots * OBJECT_WORDS;
    state.subscriptions = subscriptions + game * SUBSCRIPTIONS * SUB_WORDS;
    state.stack = stack + game * QUEUE * FRAME_WORDS;
    state.stats = stats + (long long)game * slots * STAT_WORDS;
    state.effects = effects + game * EFFECTS * EFFECT_WORDS;
    state.turn_objects = turn_objects + (long long)game * slots * TURN_OBJECT_WORDS;
    state.look_state = look;
    state.library_positions = library_positions + (long long)game * library_banks * slots * 2;
    state.library_position_banks = library_banks;
    state.templates = templates;
    state.template_count = template_count;
    state.definitions = definitions;
    state.definition_count = definition_count;
    state.slots = slots;
    SourceInfoState info = {header, state.objects, state.stats, state.subscriptions,
        pending + game * QUEUE * FRAME_WORDS, state.stack, requirements, program_count,
        source_facts + game * SOURCE_FACTS * SOURCE_FACT_WORDS, state.effects, slots, definitions,
        definition_count, 0, 0, -1, state.turn_objects, {colors, color_count}, search_definitions,
        search_definition_count};
    state.source_info = &info;
    for (int variant = 0; variant < LOOK_QUERY_VARIANTS; ++variant) {
        // The two-card world has five distinct outcomes: keep both in either
        // order, move either one, or move both. A one-card world has two.
        if (look[LS_AMOUNT] == 1 && variant != 0 && variant != 2) {
            continue;
        }
        int command[COMMAND_WORDS] = {CMD_LOOK_CHOICE, look[LS_PLAYER],
            variant < 2 ? 0 : variant - 1, variant == 1 ? 1 : 0, 0};
        int error = 0, mode = header[H_MODE];
        bool accepted = query_look_choice(state, command, error, mode);
        out[variant * 3] = accepted;
        out[variant * 3 + 1] = error;
        out[variant * 3 + 2] = mode;
    }
}
