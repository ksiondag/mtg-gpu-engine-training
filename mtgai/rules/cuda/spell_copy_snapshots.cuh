// CR608.2h/707.10: a delayed untargeted copy can use a departed spell's last
// known decisions. A trigger-instance key never aliases a reused stack row.
__device__ bool spell_copy_snapshot_referenced(const ActionState &state, int instance) {
    if (instance <= 0) {
        return false;
    }
    const int *pending = state.source_info->pending;
    for (int index = 0; index < QUEUE; ++index) {
        const int *frame = pending + index * FRAME_WORDS;
        if (frame[FR_VALID] && frame[FR_INSTANCE] == instance) {
            return true;
        }
    }
    return stack_instance_index(state.stack, state.header[H_STACK_COUNT], instance) >= 0;
}

__device__ int available_spell_copy_snapshot(const ActionState &state, int rank) {
    for (int index = 0; index < SPELL_COPY_SNAPSHOTS; ++index) {
        const int *row = state.spell_copy_snapshots + index * SPELL_COPY_SNAPSHOT_WORDS;
        if (!spell_copy_snapshot_referenced(state, row[COPY_SNAPSHOT_TRIGGER_INSTANCE]) &&
            rank-- == 0) {
            return index;
        }
    }
    return -1;
}

__device__ void write_spell_copy_snapshot(int *row, const int *frame, const int *objects) {
    const int *source = objects + frame[FR_SOURCE] * OBJECT_WORDS;
    row[COPY_SNAPSHOT_DEFINITION] = source[F_DEFINITION];
    row[COPY_SNAPSHOT_PRINTED_DEFINITION] = source[F_PRINTED_DEFINITION];
    for (int word = 0; word < FRAME_WORDS; ++word) {
        row[SPELL_COPY_SNAPSHOT_FRAME + word] = frame[word];
    }
}

__device__ void capture_spell_copy_snapshot(
    const ActionState &state, int index, int trigger_instance, int original_instance) {
    int original =
        stack_instance_index(state.stack, state.header[H_STACK_COUNT], original_instance);
    if (original < 0) {
        fail(state.header, ERR_PROGRAM);
        return;
    }
    int *row = state.spell_copy_snapshots + index * SPELL_COPY_SNAPSHOT_WORDS;
    write_spell_copy_snapshot(row, state.stack + original * FRAME_WORDS, state.objects);
    row[COPY_SNAPSHOT_TRIGGER_INSTANCE] = trigger_instance;
}

// Every currently supported spell-stack departure calls this before the object
// moves or the frame is erased. Live frame choices are preferred until then.
__device__ void preserve_departing_spell(
    const SourceInfoState &source_info, int *snapshots, const int *frame) {
    for (int index = 0; index < SPELL_COPY_SNAPSHOTS; ++index) {
        int *row = snapshots + index * SPELL_COPY_SNAPSHOT_WORDS;
        if (row[COPY_SNAPSHOT_TRIGGER_INSTANCE] &&
            row[SPELL_COPY_SNAPSHOT_FRAME + FR_INSTANCE] == frame[FR_INSTANCE]) {
            write_spell_copy_snapshot(row, frame, source_info.objects);
        }
    }
}
