// Current observed colors override printing metadata only for this lifetime.
// Missing observations (-2) fall back; explicit unknown (-1) stays unknown.
__device__ int current_public_colors(
    const int *object, const PublicCardTypesView &definitions, const int *stats = nullptr) {
    if (stats && stats[STAT_INCARNATION] == object[F_INCARNATION] &&
        stats[STAT_CURRENT_COLORS] != -2) {
        int colors = stats[STAT_CURRENT_COLORS];
        return colors < 0 || (colors & ~31) ? -1 : colors;
    }
    if (object[F_DEFINITION] <= 0) {
        return -1;
    }
    const int *card =
        find_card_definition(definitions.rows, definitions.count, object[F_DEFINITION]);
    if (card && card[CARD_COLORS] >= 0 && !(card[CARD_COLORS] & ~31)) {
        return card[CARD_COLORS];
    }
    for (int index = 0; index < definitions.colors.count; ++index) {
        const int *row = definitions.colors.rows + index * 2;
        if (row[0] == object[F_DEFINITION]) {
            int colors = row[1];
            return colors < 0 || (colors & ~31) ? -1 : colors;
        }
    }
    return -1;
}
