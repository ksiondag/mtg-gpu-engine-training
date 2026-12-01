// Read-only native eligibility. Row/column zero is the defending player for attacks.
// Complete declarations still pass the maintained commit service.
extern "C" __global__ void rules_policy_combat(const int *all_headers, const int *all_objects,
    const int *all_stats, const int *all_combat, const int *all_effects,
    const int *all_subscriptions, const int *all_look_history, const int *all_look_known,
    const int *definitions, int definition_count, const int *all_meta, int meta_words,
    int cursor_word, const int *all_records, int *all_members, signed char *all_edges, int games,
    int slots) {
    int game = blockIdx.x;
    if (game >= games) {
        return;
    }
    const int *header = all_headers + game * HEADER_WORDS;
    const int *objects = all_objects + (long long)game * slots * OBJECT_WORDS;
    const int *stats = all_stats + (long long)game * slots * STAT_WORDS;
    const int *combat = all_combat + (long long)game * slots * COMBAT_WORDS;
    const int *effects = all_effects + game * EFFECTS * EFFECT_WORDS;
    const int *subscriptions = all_subscriptions + game * SUBSCRIPTIONS * SUB_WORDS;
    int *members = all_members + game * slots;
    signed char *edges = all_edges + (long long)game * slots * slots;
    bool attack = header[H_MODE] == M_TURN_ACTION && header[H_TURN_STEP] == STEP_DECLARE_ATTACKERS;
    bool block = header[H_MODE] == M_TURN_ACTION && header[H_TURN_STEP] == STEP_DECLARE_BLOCKERS;
    int actor = attack ? header[H_ACTIVE] : 1 - header[H_ACTIVE];
    for (int slot = threadIdx.x; slot < slots; slot += blockDim.x) {
        members[slot] = 0;
        const int *object = objects + slot * OBJECT_WORDS;
        if (!slot || (!attack && !block) || object[F_ZONE] != Z_BATTLEFIELD ||
            object[F_CONTROLLER] != actor || object[F_CREATURE] == 0 || object[F_TAPPED] == 1) {
            continue;
        }
        if (!header[H_COMBAT_KNOWN] || object[F_CREATURE] < 0 || object[F_TAPPED] < 0) {
            members[slot] = -1;
            continue;
        }
        members[slot] = attack ? attacker_eligibility(effects, header, objects, stats, combat, slot,
                                     object[F_INCARNATION], slots, subscriptions,
                                     all_look_history + game * PLAYER_COUNT,
                                     all_look_known + game * PLAYER_COUNT)
                               : 1;
    }
    __syncthreads();
    for (int item = threadIdx.x; item < slots * slots; item += blockDim.x) {
        int source = item / slots, target = item % slots;
        edges[item] = 0;
        if (members[source] != 1) {
            continue;
        }
        if (attack) {
            int declaration[DECLARATION_WORDS] = {source,
                objects[source * OBJECT_WORDS + F_INCARNATION],
                target ? DEFENDER_PLANESWALKER : DEFENDER_PLAYER, target ? target : 1 - actor,
                target ? objects[target * OBJECT_WORDS + F_INCARNATION] : 0};
            edges[item] = valid_defender(
                header, objects, declaration, slots, {definitions, definition_count});
            if (edges[item] == 1 && target) {
                int prefix[POLICY_PHYSICAL_SLOTS * DECLARATION_WORDS];
                int count = 0;
                int cursor = all_meta[game * meta_words + cursor_word];
                for (int index = 0; index < cursor; ++index) {
                    const int *record = all_records + game * POLICY_RECORD_WORDS + index * 4;
                    if (record[2] < 0) {
                        continue;
                    }
                    int *row = prefix + count++ * DECLARATION_WORDS;
                    row[D_SLOT] = record[0];
                    row[D_INCARNATION] = record[1];
                    row[D_DEFENDER_KIND] = record[2] ? DEFENDER_PLANESWALKER : DEFENDER_PLAYER;
                    row[D_DEFENDER] = record[2] ? record[2] : 1 - actor;
                    row[D_DEFENDER_INCARNATION] = record[3];
                }
                for (int word = 0; word < DECLARATION_WORDS; ++word) {
                    prefix[count * DECLARATION_WORDS + word] = declaration[word];
                }
                int error = planeswalker_attack_limits_error(
                    effects, header, objects, subscriptions, prefix, 0, count + 1, slots);
                edges[item] = error == ERR_COMMAND ? 0 : error ? -1 : 1;
            }
        } else if (target > 0 && combat[target * COMBAT_WORDS + CB_ATTACKING]) {
            edges[item] = blocker_eligibility(header, objects, stats, combat, source,
                objects[source * OBJECT_WORDS + F_INCARNATION], target,
                objects[target * OBJECT_WORDS + F_INCARNATION], slots);
        }
    }
}
