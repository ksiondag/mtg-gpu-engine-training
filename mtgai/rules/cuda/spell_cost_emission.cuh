// Bounded derivative source x additional-cost expansion. Every emitted row is a
// complete native target/cost proposal; no one witness/minimum hides a branch.
__device__ void query_spell_cost_emission(const ActionState &state, const int *roots,
    const int *players, bool asked, int root_count, int capacity, int *choices, int *outcomes,
    int *invoices, int *summary, const int *payments, int payment_capacity,
    const int *observations) {
    int mode = state.header[H_MODE];
    summary[0] = summary[1] = 0;
    summary[2] = mode;
    for (int row = 0; row < capacity; ++row) {
        for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
            choices[row * ANNOUNCEMENT_WORDS + word] = 0;
        }
        outcomes[row * 3] = outcomes[row * 3 + 1] = 0;
        outcomes[row * 3 + 2] = mode;
        for (int word = 0; word < MANA_TYPE_COUNT + 3; ++word) {
            invoices[row * (MANA_TYPE_COUNT + 3) + word] = word ? 0 : -1;
        }
    }
    if (!asked) {
        return;
    }
    for (int root = 0; root < root_count; ++root) {
        const int *proposal = roots + root * ANNOUNCEMENT_WORDS;
        if (proposal[ANN_KIND] != ANN_KIND_CAST) {
            continue;
        }
        int source = proposal[ANN_SLOT];
        if (source <= 0 || source >= state.slots) {
            summary[1] = ERR_STALE;
            continue;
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
        if (!card ||
            (!card[CARD_SACRIFICE_OR_PAY_TYPES] && !card[CARD_BEHOLD_SUBTYPE] &&
                !spell_selected_discard_cost(card, state.objects[source * OBJECT_WORDS + F_ZONE],
                    proposal[ANN_FLASHBACK_OPTION]))) {
            continue;
        }
        for (int participant = 0; participant < state.slots; ++participant) {
            int request[ANNOUNCEMENT_WORDS], invoice[MANA_TYPE_COUNT + 3];
            for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
                request[word] = proposal[word];
            }
            int error = 0, result_mode = mode;
            bool accepted = query_spell_cost_completion(state, request, players[root], payments,
                payment_capacity, observations, true, 0, participant, error, result_mode, invoice);
            bool uncertain = (error && error != ERR_COMMAND && error != ERR_STALE) ||
                             (!error && result_mode != mode);
            if (!accepted && !uncertain) {
                continue;
            }
            if (summary[0] == capacity) {
                summary[1] = ERR_CAPACITY;
                return;
            }
            int row = summary[0]++;
            for (int word = 0; word < ANNOUNCEMENT_WORDS; ++word) {
                choices[row * ANNOUNCEMENT_WORDS + word] = request[word];
            }
            for (int word = 0; word < MANA_TYPE_COUNT + 3; ++word) {
                invoices[row * (MANA_TYPE_COUNT + 3) + word] = invoice[word];
            }
            outcomes[row * 3] = accepted;
            outcomes[row * 3 + 1] = error;
            outcomes[row * 3 + 2] = result_mode;
            if (uncertain && !summary[1]) {
                summary[1] = error ? error : ERR_UNKNOWN;
            }
        }
    }
}
