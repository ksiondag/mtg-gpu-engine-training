// Player permissions are independent of the source after their effect resolves.
// Retain the granted part separately so cleanup preserves the rooted base limit.
__device__ bool grant_land_plays_this_turn(int *header, int player, int amount) {
    if (player < 0 || player >= PLAYER_COUNT || amount < 0) {
        fail(header, ERR_PROGRAM);
        return false;
    }
    int limit = header[H_LAND_LIMIT0 + player];
    int temporary = header[H_TEMPORARY_LAND_PLAYS0 + player];
    if (limit > 2147483647 - amount || temporary > 2147483647 - amount) {
        fail(header, ERR_CAPACITY);
        return false;
    }
    header[H_LAND_LIMIT0 + player] += amount;
    header[H_TEMPORARY_LAND_PLAYS0 + player] += amount;
    return true;
}

// CR 514.2: "until the end of your next turn" ends at the next cleanup
// of that player on a turn after creation, not their current cleanup.
__device__ void expire_exile_play_permissions(int *header) {
    for (int index = 0; index < PLAY_PERMISSIONS; ++index) {
        int *row = header + PLAY_PERMISSION_HEADER + index * PLAY_PERMISSION_WORDS;
        if (row[PP_SLOT] && row[PP_PLAYER] == header[H_ACTIVE] &&
            row[PP_CREATED_TURN] < header[H_TURN]) {
            row[PP_SLOT] = 0;
        }
    }
}

__device__ void expire_land_permissions(int *header) {
    for (int player = 0; player < PLAYER_COUNT; ++player) {
        header[H_LAND_LIMIT0 + player] -= header[H_TEMPORARY_LAND_PLAYS0 + player];
        header[H_TEMPORARY_LAND_PLAYS0 + player] = 0;
    }
}
