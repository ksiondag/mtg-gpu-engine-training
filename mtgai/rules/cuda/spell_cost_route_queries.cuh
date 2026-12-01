// Cost-only compatibility against one actual mana route. This does not prove
// affordability, target legality or joint compatibility of several resources.
__device__ bool query_spell_cost_route(const ActionState &state, const int *proposal,
    const int *route, int player, const int *payments, int payment_capacity,
    const int *observations, int &error, int &mode) {
    int header[HEADER_WORDS];
    for (int word = 0; word < HEADER_WORDS; ++word) {
        header[word] = state.header[word];
    }
    SourceInfoState information = *state.source_info;
    information.header = header;
    ActionState query = state;
    query.header = header;
    query.source_info = &information;
    mode = header[H_MODE];
    if ((proposal[ANN_KIND] != ANN_KIND_CAST && proposal[ANN_KIND] != ANN_KIND_ACTIVATE) ||
        route[ANN_KIND] != ANN_KIND_ACTIVATE) {
        error = ERR_COMMAND;
        mode = M_ERROR;
        return false;
    }
    int source = proposal[ANN_SLOT];
    if (source <= 0 || source >= state.slots ||
        state.objects[source * OBJECT_WORDS + F_INCARNATION] != proposal[ANN_INCARNATION]) {
        error = ERR_STALE;
        mode = M_ERROR;
        return false;
    }
    int definition = state.objects[source * OBJECT_WORDS + F_DEFINITION];
    if (proposal[ANN_KIND] == ANN_KIND_ACTIVATE) {
        const int *ability =
            state.objects[source * OBJECT_WORDS + F_ZONE] == Z_HAND
                ? activated_ability(query, definition, proposal[ANN_ABILITY])
                : resolve_activated_ability(query, source, proposal[ANN_ABILITY], player);
        if (!ability || ability[ACTIVATION_MANA]) {
            error = header[H_ERROR] ? header[H_ERROR] : ERR_UNSUPPORTED;
            mode = M_ERROR;
            return false;
        }
        int production[5];
        if (!query_mana_activation(state, route, player, payments, payment_capacity, observations,
                error, mode, production)) {
            return false;
        }
        int request[ANNOUNCEMENT_WORDS];
        for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
            request[word] = proposal[word];
        }
        request[ANN_PLAN_START] = 0;
        request[ANN_PLAN_COUNT] = 1;
        int payment[PAYMENT_SOURCE_WORDS] = {};
        payment[PAY_SLOT] = route[ANN_SLOT];
        payment[PAY_INCARNATION] = route[ANN_INCARNATION];
        payment[PAY_ABILITY] = route[ANN_ABILITY];
        payment[PAY_MANA_CHOICE] = route[ANN_MANA_CHOICE];
        // A current mana source may also own this activation. Only the
        // maintained cost guards decide whether it is needed for a tap cost.
        // Full native announcement still certifies every positive witness.
        bool accepted =
            validate_activation_tap_cost(query, source, ability, request, player, payment) &&
            validate_selected_tap_cost(query, source, ability, request, player, payment);
        error = header[H_ERROR];
        mode = header[H_MODE];
        return accepted;
    }
    const int *card = nullptr;
    for (int index = 0; index < state.definition_count; ++index) {
        const int *row = state.definitions + index * CARD_WORDS;
        if (row[CARD_DEFINITION] == definition) {
            card = row;
            break;
        }
    }
    int origin = state.objects[source * OBJECT_WORDS + F_ZONE];
    int discard =
        card ? spell_selected_discard_cost(card, origin, proposal[ANN_FLASHBACK_OPTION]) : 0;
    if (origin != Z_HAND && !(origin == Z_GRAVEYARD && discard)) {
        error = ERR_STALE;
        mode = M_ERROR;
        return false;
    }
    if (!card || int(!!card[CARD_SACRIFICE_OR_PAY_TYPES]) + int(!!card[CARD_BEHOLD_SUBTYPE]) +
                         int(!!discard) !=
                     1) {
        error = definition <= 0 ? ERR_UNKNOWN : ERR_UNSUPPORTED;
        mode = M_ERROR;
        return false;
    }
    int production[5];
    if (!query_mana_activation(state, route, player, payments, payment_capacity, observations,
            error, mode, production)) {
        return false;
    }
    // The shared guards consume an ordinary PAY record and consult the actual
    // selected native ability. They deliberately permit tap-only mana followed
    // by additional sacrifice and reject consuming that witness for mana.
    int request[ANNOUNCEMENT_WORDS];
    for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
        request[word] = proposal[word];
    }
    request[ANN_PLAN_START] = 0;
    request[ANN_PLAN_COUNT] = 1;
    int payment[PAYMENT_SOURCE_WORDS] = {};
    payment[PAY_SLOT] = route[ANN_SLOT];
    payment[PAY_INCARNATION] = route[ANN_INCARNATION];
    payment[PAY_ABILITY] = route[ANN_ABILITY];
    payment[PAY_MANA_CHOICE] = route[ANN_MANA_CHOICE];
    int events = 0, departures = 0;
    if (discard) {
        ManaSourceActivation production;
        if (!prepare_mana_source(query, route[ANN_SLOT], route[ANN_INCARNATION], route[ANN_ABILITY],
                player, route[ANN_MANA_CHOICE], production)) {
            error = header[H_ERROR];
            mode = header[H_MODE];
            return false;
        }
        departures = production.departure_facts;
    }
    ManaCostView unused_cost = {};
    DiscardPlan discard_plan = {};
    bool accepted =
        select_additional_spell_cost(query, card, request, unused_cost) &&
        preflight_behold(query, card, request, player, unused_cost, events) &&
        behold_survives_mana_plan(query, request, payment) &&
        preflight_spell_sacrifice(query, card, request, player, payment, departures) &&
        validate_selected_discard_cost(query, discard, request, player, departures, discard_plan);
    error = header[H_ERROR];
    mode = header[H_MODE];
    return accepted;
}
