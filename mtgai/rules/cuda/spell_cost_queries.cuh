// Physical additional-cost domains. This service only constructs proposals;
// shared CAST target completion and ordinary native preflight certify each row.
// Row0 means additional mana. Positive rows retain their physical slot identity.
__device__ bool query_spell_cost_completion(const ActionState &state, int *request, int player,
    const int *payments, int payment_capacity, const int *observations, bool staged,
    int frozen_roles, int participant, int &error, int &mode, int *invoice) {
    if (invoice) {
        for (int word = 0; word < MANA_TYPE_COUNT + 3; ++word) {
            invoice[word] = 0;
        }
        invoice[0] = -1;
    }
    mode = state.header[H_MODE];
    int source = request[ANN_SLOT];
    if (request[ANN_KIND] != ANN_KIND_CAST || source <= 0 || source >= state.slots ||
        participant < 0 || participant >= state.slots || request[ANN_COST_CHOICE] ||
        request[ANN_SACRIFICE_SLOT] || request[ANN_SACRIFICE_INCARNATION] ||
        request[ANN_BEHOLD_SLOT] || request[ANN_BEHOLD_INCARNATION] ||
        request[ANN_BEHOLD_DEFINITION] || request[ANN_DISCARD_SLOT] ||
        request[ANN_DISCARD_INCARNATION]) {
        error = ERR_COMMAND;
        mode = M_ERROR;
        return false;
    }
    int definition = state.objects[source * OBJECT_WORDS + F_DEFINITION];
    const int *card = nullptr;
    for (int index = 0; index < state.definition_count; ++index) {
        const int *row = state.definitions + index * CARD_WORDS;
        if (row[CARD_DEFINITION] == definition) {
            card = row;
            break;
        }
    }
    int discard =
        card ? spell_selected_discard_cost(card, state.objects[source * OBJECT_WORDS + F_ZONE],
                   request[ANN_FLASHBACK_OPTION])
             : 0;
    if (!card || int(!!card[CARD_SACRIFICE_OR_PAY_TYPES]) + int(!!card[CARD_BEHOLD_SUBTYPE]) +
                         int(!!discard) !=
                     1) {
        error = definition <= 0 ? ERR_UNKNOWN : ERR_UNSUPPORTED;
        mode = M_ERROR;
        return false;
    }
    if (discard) {
        request[ANN_DISCARD_SLOT] = participant;
        request[ANN_DISCARD_INCARNATION] =
            participant ? state.objects[participant * OBJECT_WORDS + F_INCARNATION] : 0;
    } else if (card[CARD_SACRIFICE_OR_PAY_TYPES]) {
        request[ANN_COST_CHOICE] =
            participant ? SPELL_COST_CHOICE_SACRIFICE : SPELL_COST_CHOICE_PAY_GENERIC;
        request[ANN_SACRIFICE_SLOT] = participant;
        request[ANN_SACRIFICE_INCARNATION] =
            participant ? state.objects[participant * OBJECT_WORDS + F_INCARNATION] : 0;
    } else if (participant) {
        const int *object = state.objects + participant * OBJECT_WORDS;
        request[ANN_BEHOLD_SLOT] = participant;
        request[ANN_BEHOLD_INCARNATION] = object[F_INCARNATION];
        // Never read an opponent hand face into a proposal. Shared native
        // validate_behold_witness still owns controller/owner/subtype/token rules.
        request[ANN_BEHOLD_DEFINITION] =
            object[F_ZONE] == Z_HAND && object[F_OWNER] == player && object[F_DEFINITION] > 0
                ? object[F_DEFINITION]
                : 0;
    }
    return query_cast_target_completion(state, request, player, payments, payment_capacity,
        observations, staged, frozen_roles, -1, 0, error, mode, staged ? invoice : nullptr);
}
