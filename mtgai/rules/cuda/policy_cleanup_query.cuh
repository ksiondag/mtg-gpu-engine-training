// Read the maintained CR514.1 hand limit without changing the live world.
// Reuse the transient membership arena after combat's query; no persistent state.
extern "C" __global__ void rules_policy_cleanup_query(const int *all_headers,
    const int *all_objects, const int *all_effects, const int *all_subscriptions, int *all_members,
    int games, int slots) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games) {
        return;
    }
    const int *header = all_headers + game * HEADER_WORDS;
    if (header[H_MODE] != M_TURN_ACTION || header[H_TURN_STEP] != STEP_CLEANUP) {
        return;
    }
    int *members = all_members + game * slots;
    const int *objects = all_objects + (long long)game * slots * OBJECT_WORDS;
    int scratch[HEADER_WORDS];
    for (int word = 0; word < HEADER_WORDS; ++word) {
        scratch[word] = header[word];
    }
    int actor = header[H_ACTIVE];
    int limit = player_maximum_hand_size(all_effects + game * EFFECTS * EFFECT_WORDS, scratch,
        objects, all_subscriptions + game * SUBSCRIPTIONS * SUB_WORDS, slots, actor);
    int count = 0;
    for (int slot = 1; slot < slots; ++slot) {
        const int *object = objects + slot * OBJECT_WORDS;
        members[slot] = object[F_ZONE] == Z_HAND && object[F_OWNER] == actor;
        if (members[slot]) {
            ++count;
        }
        if (members[slot] && (object[F_DEFINITION] <= 0 || object[F_INCARNATION] <= 0)) {
            scratch[H_ERROR] = ERR_UNKNOWN;
        }
    }
    members[0] = scratch[H_ERROR] || !header[H_TURN_CYCLE] || limit < 0 || count <= limit
                     ? -1
                     : count - limit;
}
