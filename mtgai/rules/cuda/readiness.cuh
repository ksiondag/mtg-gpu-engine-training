// CR 302.6/702.10: attacking and paying {T}/{Q} share this continuity rule.
// A positive continuity fact needs no haste lookup; otherwise an unknown fact
// remains unknown unless known haste grants permission. Return -1/0/1.
__device__ int creature_ready(const int *combat, const int *stats, int incarnation, int keywords) {
    int since = combat[CB_CONTROLLED_SINCE_START];
    bool continuity_known =
        combat[CB_KNOWN] && combat[CB_INCARNATION] == incarnation && since >= -1 && since <= 1;
    if (continuity_known && since == 1) {
        return 1;
    }
    if (!current_keywords_known(stats) || stats[STAT_INCARNATION] != incarnation || keywords < 0 ||
        (keywords & ~KEYWORD_MASK)) {
        return -1;
    }
    return (keywords & KW_HASTE) ? 1 : continuity_known && since == 0 ? 0 : -1;
}
