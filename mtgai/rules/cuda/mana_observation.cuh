// Append-only optional native mutation evidence. Observation never fails rules.
__device__ void observe_mana(const ManaObservationView &observer, const int *header, int kind,
    int player, int source, int incarnation, int definition, int ability, int color,
    int restriction, int amount, int reason, int instance, int physical_kind,
    int printed_definition) {
    if (!observer.arena || !observer.capacity) {
        return;
    }
    int *arena = observer.arena;
    int row = arena[0];
    if (observer.capacity < 0 || row < 0 || row >= observer.capacity) {
        arena[1] = 1;
        return;
    }
    int values[MANA_OBSERVATION_WORDS] = {kind, player, source, incarnation, definition, ability,
        color, restriction, amount, reason, header[H_ANNOUNCEMENT_FRAME], instance, header[H_STEPS],
        header[H_COMMAND], header[H_TURN], header[H_TURN_STEP], physical_kind, printed_definition};
    int *record = arena + 3 + (long long)row * MANA_OBSERVATION_WORDS;
    for (int word = 0; word < MANA_OBSERVATION_WORDS; ++word) {
        record[word] = values[word];
    }
    arena[0] = row + 1;
}

// Native physical provenance, captured before departure. A real card does not
// cease or enter the vacant-slot allocator; tokens and copies have exact lives.
__device__ int mana_observation_physical_kind(const int *object) {
    if (object[F_TOKEN] > 0) {
        return MPK_TOKEN;
    }
    if (object[F_SPELL_COPY] > COPY_KIND_NONE) {
        return MPK_COPY;
    }
    if (object[F_TOKEN] == 0 && object[F_SPELL_COPY] == COPY_KIND_NONE &&
        object[F_PRINTED_DEFINITION] > 0) {
        return MPK_REAL_CARD;
    }
    return MPK_UNKNOWN;
}
