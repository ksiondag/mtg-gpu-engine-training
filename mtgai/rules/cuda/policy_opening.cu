// Decision and environment inputs for the native CR103 London opening service.
// This adapter never deals, shuffles, bottoms or changes an active player itself.

__device__ void policy_opening_command(
    int *header, int *command, int operation, int player, int first, int second) {
    command[0] = CMD_OPENING;
    command[1] = operation;
    command[2] = player;
    command[3] = first;
    command[4] = second;
    // The owner has verified the prior input is consumed. Reuse its input slot.
    header[H_COMMAND] = 0;
    header[H_COMMAND_COUNT] = 1;
}

__device__ void policy_opening_prepare(
    int *header, const int *objects, int *meta, int *offers, int *command, int slots) {
    int stage = header[H_OPENING_STAGE];
    int actor = 0;
    int count = 0;
    meta[PM_MODE] = PMODE_OPENING;
    if (stage == 1 || stage == 3) {
        actor = header[H_OPENING_DEAL_PLAYER];
        policy_opening_command(header, command, OPENING_DEAL, actor, 0, 0);
        meta[PM_ACTOR] = actor;
        meta[PM_STATUS] = 0;
        return;
    }
    if (stage == 0) {
        actor = header[H_OPENING_CHOOSER];
        for (int first = 0; first < 2; ++first) {
            if (count >= POLICY_OFFERS) {
                policy_fault(meta, 9008);
                return;
            }
            offers[count * 3] = PF_START;
            offers[count * 3 + 1] = actor;
            offers[count * 3 + 2] = first;
            ++count;
        }
    } else if (stage == 2) {
        actor = header[H_OPENING_DECIDER];
        if (count >= POLICY_OFFERS) {
            policy_fault(meta, 9008);
            return;
        }
        offers[count * 3] = PF_KEEP;
        offers[count * 3 + 1] = actor;
        offers[count * 3 + 2] = 0;
        ++count;
        if (header[H_OPENING_COUNT0 + actor] < 7) {
            if (count >= POLICY_OFFERS) {
                policy_fault(meta, 9008);
                return;
            }
            offers[count * 3] = PF_MULLIGAN;
            offers[count * 3 + 1] = actor;
            offers[count * 3 + 2] = 0;
            ++count;
        }
    } else if (stage == 4) {
        actor = header[H_ACTIVE];
        if (!header[H_OPENING_BOTTOM0 + actor]) {
            actor = 1 - actor;
        }
        if (header[H_OPENING_BOTTOM0 + actor]) {
            for (int slot = 1; slot < slots; ++slot) {
                if (objects[slot * OBJECT_WORDS + F_ZONE] == Z_HAND &&
                    objects[slot * OBJECT_WORDS + F_OWNER] == actor) {
                    if (count >= POLICY_OFFERS) {
                        policy_fault(meta, 9008);
                        return;
                    }
                    offers[count * 3] = PF_BOTTOM;
                    offers[count * 3 + 1] = actor;
                    offers[count * 3 + 2] = slot;
                    ++count;
                }
            }
        } else {
            actor = header[H_ACTIVE];
            policy_opening_command(header, command, OPENING_BEGIN, actor, 0, 0);
            meta[PM_ACTOR] = actor;
            meta[PM_STATUS] = 0;
            return;
        }
    } else {
        policy_fault(meta, 9006);
        return;
    }
    if (actor < 0 || actor >= 2 || !count) {
        policy_fault(meta, 9004);
        return;
    }
    meta[PM_ACTOR] = actor;
    meta[PM_STATUS] = 1;
    meta[PM_OFFER_COUNT] = count;
    meta[PM_TURN] = header[H_TURN];
    meta[PM_STEP] = header[H_TURN_STEP];
    meta[PM_BOUNDARY_STEPS] = header[H_STEPS];
    ++meta[PM_REQUEST];
    ++meta[PM_DECISION_ID];
}

__device__ void policy_opening_select(
    int *header, const int *objects, int *meta, const int *handle, int *command) {
    int family = handle[2], player = meta[PM_ACTOR];
    int operation = family == PF_START      ? OPENING_START_PLAYER
                    : family == PF_MULLIGAN ? OPENING_MULLIGAN
                    : family == PF_KEEP     ? OPENING_KEEP
                    : family == PF_BOTTOM   ? OPENING_BOTTOM
                                            : 0;
    if (!operation) {
        policy_fault(meta, 9001);
        return;
    }
    int first = handle[4];
    int second = family == PF_BOTTOM ? objects[first * OBJECT_WORDS + F_INCARNATION] : 0;
    policy_opening_command(header, command, operation, player, first, second);
    meta[PM_STATUS] = 0;
    meta[PM_OFFER_COUNT] = 0;
    ++meta[PM_REQUEST];
    ++meta[PM_SEMANTIC_DECISIONS];
}
