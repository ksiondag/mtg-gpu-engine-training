// Constructor/reset-only chance. Never called on an in-progress game.
// The ordinary shuffle service owns the random stream and unbiased sampling.
extern "C" __global__ void rules_initial_shuffle(int *headers, const int *objects,
    int *turn_objects, const long long *seeds, const bool *mask, int games, int slots) {
    int game = blockIdx.x * blockDim.x + threadIdx.x;
    if (game >= games || !mask[game]) {
        return;
    }
    int *h = headers + game * HEADER_WORDS;
    if (h[H_MODE] != M_OPENING || h[H_OPENING_STAGE] || seeds[game] < 0 ||
        seeds[game] > 0xffffffffLL) {
        fail(h, ERR_COMMAND);
        return;
    }
    unsigned int random = (unsigned int)seeds[game];
    int orders[PLAYER_COUNT][LIBRARY_SHUFFLE_CAPACITY];
    int counts[PLAYER_COUNT] = {0};
    for (int slot = 1; slot < slots; ++slot) {
        const int *o = objects + ((long long)game * slots + slot) * OBJECT_WORDS;
        if (o[F_ZONE] == Z_VOID) {
            continue;
        }
        int owner = o[F_OWNER];
        if (owner < 0 || owner >= PLAYER_COUNT) {
            fail(h, ERR_COMMAND);
            return;
        }
        if (o[F_ZONE] == Z_SIDEBOARD) {
            const int *t = turn_objects + ((long long)game * slots + slot) * TURN_OBJECT_WORDS;
            if (h[H_OUTSIDE_FORMAT] != OUTSIDE_FORMAT_SANCTIONED_SIDEBOARD ||
                !(h[H_OUTSIDE_COMPLETE] & (1 << owner)) || o[F_INCARNATION] != 1 ||
                t[TO_OUTSIDE_ELIGIBILITY_LIFETIME] != o[F_INCARNATION] ||
                o[F_CONTROLLER] != owner || o[F_TOKEN] != 0 || o[F_SPELL_COPY] != 0 ||
                o[F_DEFINITION] <= 0 || o[F_PRINTED_DEFINITION] != o[F_DEFINITION]) {
                fail(h, ERR_COMMAND);
                return;
            }
            // Declared sideboards neither enter the library nor consume chance draws.
            continue;
        }
        if (o[F_ZONE] != Z_LIBRARY || counts[owner] == LIBRARY_SHUFFLE_CAPACITY) {
            fail(h, ERR_COMMAND);
            return;
        }
        orders[owner][counts[owner]++] = slot;
    }
    for (int player = 0; player < PLAYER_COUNT; ++player) {
        for (int index = counts[player] - 1; index > 0; --index) {
            int other = 0;
            if (!shuffle_below(random, index + 1, other)) {
                fail(h, ERR_CAPACITY);
                return;
            }
            int temporary = orders[player][index];
            orders[player][index] = orders[player][other];
            orders[player][other] = temporary;
        }
    }
    int chooser = 0;
    if (!shuffle_below(random, PLAYER_COUNT, chooser)) {
        fail(h, ERR_CAPACITY);
        return;
    }
    for (int player = 0; player < PLAYER_COUNT; ++player) {
        for (int index = 0; index < counts[player]; ++index) {
            int slot = orders[player][index];
            int *t = turn_objects + ((long long)game * slots + slot) * TURN_OBJECT_WORDS;
            t[TO_LIBRARY_RANK] = index;
            t[TO_LIBRARY_LOWER_PLUS_ONE] = t[TO_LIBRARY_UPPER_PLUS_ONE] = 0;
        }
    }
    h[H_SHUFFLE_RNG] = (int)random;
    h[H_OPENING_CHOOSER] = chooser;
}
