// CR 301.5c/704.5n: illegal Equipment links end at a state-based check.
// The profile admits ordinary Equipment; subtype/copy-changing effects and
// attachment-trigger occurrences are extended when their card services arrive.
__device__ int equipment_link_state(const int *objects, int slots, int slot) {
    const int *source = objects + slot * OBJECT_WORDS;
    int target = source[F_ATTACHED], incarnation = source[F_ATTACHED_INCARNATION];
    if (target < 0 || (target > 0 && incarnation <= 0)) {
        return -1;
    }
    if (!target) {
        return 0;
    }
    if (source[F_CREATURE] < 0) {
        return -1;
    }
    if (source[F_CREATURE] == 1 || !live_source(objects, target, incarnation, slots) ||
        target == slot) {
        return 1;
    }
    int creature = objects[target * OBJECT_WORDS + F_CREATURE];
    return creature < 0 ? -1 : creature == 1 ? 0 : 1;
}

__device__ bool refresh_equipment_links(int *header, int *objects, int slots,
    const int *definitions, int definition_count, int *turn_objects) {
    // Preflight all live Equipment before mutating any link.
    for (int slot = 1; slot < slots; ++slot) {
        const int *source = objects + slot * OBJECT_WORDS;
        if (source[F_ZONE] != Z_BATTLEFIELD) {
            continue;
        }
        const int *definition =
            find_card_definition(definitions, definition_count, source[F_DEFINITION]);
        if (definition && definition[CARD_EQUIPMENT] &&
            equipment_link_state(objects, slots, slot) < 0) {
            fail(header, ERR_UNKNOWN);
            return false;
        }
    }
    for (int slot = 1; slot < slots; ++slot) {
        int *source = objects + slot * OBJECT_WORDS;
        if (source[F_ZONE] != Z_BATTLEFIELD) {
            continue;
        }
        const int *definition =
            find_card_definition(definitions, definition_count, source[F_DEFINITION]);
        if (definition && definition[CARD_EQUIPMENT] &&
            equipment_link_state(objects, slots, slot) == 1) {
            source[F_ATTACHED] = source[F_ATTACHED_INCARNATION] = 0;
            turn_objects[slot * TURN_OBJECT_WORDS + TO_ATTACHMENT_TIMESTAMP] = 0;
        }
    }
    return true;
}
