// Stack instances and source-card lifetimes are distinct identities.
__device__ int stack_instance_index(const int *stack, int count, int instance) {
    for (int index = 0; index < count; ++index) {
        const int *frame = stack + index * FRAME_WORDS;
        if (frame[FR_VALID] && frame[FR_INSTANCE] == instance) {
            return index;
        }
    }
    return -1;
}

__device__ int target_spell_index(
    const int *header, const int *stack, const int *item, int source, int incarnation) {
    int related = item[FR_RELATED_STACK_INSTANCE];
    if ((target_profile(item[FR_TARGET_FILTER]) ==
                TARGET_FILTER_TRIGGERED_ABILITY_OR_COLORLESS_SPELL ||
            target_profile(item[FR_TARGET_FILTER]) ==
                TARGET_FILTER_ACTIVATED_OR_TRIGGERED_ABILITY) &&
        source <= -4 && incarnation == 0) {
        int instance = -3 - source;
        int index = stack_instance_index(stack, header[H_STACK_COUNT], instance);
        return index >= 0 && instance != item[FR_INSTANCE] && (!related || instance == related)
                   ? index
                   : -1;
    }
    for (int index = 0; index < header[H_STACK_COUNT]; ++index) {
        const int *frame = stack + index * FRAME_WORDS;
        if (frame[FR_VALID] && frame[FR_SPELL] == 1 && frame[FR_INSTANCE] != item[FR_INSTANCE] &&
            (!related || frame[FR_INSTANCE] == related) && frame[FR_SOURCE] == source &&
            frame[FR_INCARNATION] == incarnation) {
            return index;
        }
    }
    return -1;
}

__device__ int legal_stack_spell_target(const int *header, const int *objects, const int *stack,
    const int *item, int source, int incarnation, int slots, const PublicCardTypesView &definitions,
    const int *stats) {
    if ((target_profile(item[FR_TARGET_FILTER]) ==
                TARGET_FILTER_TRIGGERED_ABILITY_OR_COLORLESS_SPELL ||
            target_profile(item[FR_TARGET_FILTER]) ==
                TARGET_FILTER_ACTIVATED_OR_TRIGGERED_ABILITY) &&
        source <= -4) {
        int index = target_spell_index(header, stack, item, source, incarnation);
        if (index < 0) {
            return 0;
        }
        const int *frame = stack + index * FRAME_WORDS;
        if (frame[FR_SPELL]) {
            return 0;
        }
        return frame[FR_ABILITY_KIND] == STACK_ABILITY_KIND_UNKNOWN
                   ? -1
                   : frame[FR_ABILITY_KIND] == STACK_ABILITY_KIND_TRIGGERED ||
                         (target_profile(item[FR_TARGET_FILTER]) ==
                                 TARGET_FILTER_ACTIVATED_OR_TRIGGERED_ABILITY &&
                             frame[FR_ABILITY_KIND] == STACK_ABILITY_KIND_ACTIVATED);
    }
    if (target_profile(item[FR_TARGET_FILTER]) == TARGET_FILTER_ACTIVATED_OR_TRIGGERED_ABILITY) {
        return 0;
    }
    if (!source_in_zone(objects, source, incarnation, slots, Z_STACK) ||
        target_spell_index(header, stack, item, source, incarnation) < 0) {
        return 0;
    }
    int profile = target_profile(item[FR_TARGET_FILTER]);
    if (profile == TARGET_FILTER_TRIGGERED_ABILITY_OR_COLORLESS_SPELL) {
        int colors = current_public_colors(objects + source * OBJECT_WORDS, definitions,
            stats ? stats + source * STAT_WORDS : nullptr);
        return colors < 0 ? -1 : colors == 0;
    }
    if (profile == TARGET_FILTER_SPELL || profile == TARGET_FILTER_SPELL_OR_CREATURE) {
        return 1;
    }
    if (profile == TARGET_FILTER_NONCREATURE_SPELL) {
        const int *current = stats ? stats + source * STAT_WORDS : nullptr;
        int types = current && current[STAT_INCARNATION] == incarnation ? current[STAT_TYPES] : -1;
        if (types < 0) {
            types =
                current_public_card_types(objects + source * OBJECT_WORDS, current, definitions);
        }
        return types < 0 ? -1 : (types & TYPE_CREATURE) == 0;
    }
    if (profile == TARGET_FILTER_CREATURE_OR_LEGENDARY_SPELL) {
        const int *object = objects + source * OBJECT_WORDS;
        const int *current = stats ? stats + source * STAT_WORDS : nullptr;
        int types = current && current[STAT_INCARNATION] == incarnation ? current[STAT_TYPES] : -1;
        int legendary =
            current && current[STAT_INCARNATION] == incarnation ? current[STAT_LEGENDARY] : -1;
        const int *printed =
            find_card_definition(definitions.rows, definitions.count, object[F_DEFINITION]);
        if (types < 0 && printed && object[F_DEFINITION] == object[F_PRINTED_DEFINITION]) {
            types = printed[CARD_TYPES];
        }
        if (legendary < 0 && printed && object[F_DEFINITION] == object[F_PRINTED_DEFINITION]) {
            legendary = printed[CARD_LEGENDARY];
        }
        if ((types >= 0 && (types & TYPE_CREATURE)) || legendary == 1) {
            return 1;
        }
        return types < 0 || legendary < 0 ? -1 : 0;
    }
    int colors = current_public_colors(objects + source * OBJECT_WORDS, definitions,
        stats ? stats + source * STAT_WORDS : nullptr);
    return colors < 0 ? -1 : (colors & (CARD_COLOR_WHITE | CARD_COLOR_BLACK)) != 0;
}
