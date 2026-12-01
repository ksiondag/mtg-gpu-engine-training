// Private, transient policy query result. Python allocates nine int32 words.
struct PolicyDamageInfo {
    int source;
    int incarnation;
    int first;
    int first_incarnation;
    int second;
    int second_incarnation;
    int total;
    int request;
    int error;
};
static_assert(sizeof(PolicyDamageInfo) == 9 * sizeof(int), "Damage query layout changed");

// Exact fields consumed by the native complete validator, including already
// resolved simultaneous packets. No hash/collision-based request lease.
static __device__ int policy_damage_packet_word(const int *event, int word) {
    const int fields[DP_PACKET_WORDS] = DP_PACKET_FIELDS;
    return event[fields[word]];
}

static __device__ bool policy_damage_lease(
    const int *header, const int *objects, const int *events, const int *record, int slots) {
    int packets = header[H_DAMAGE_PACKET_COUNT];
    if (header[H_MODE] != M_DAMAGE_ASSIGNMENT ||
        record[DP_REQUEST] != header[H_DAMAGE_REQUEST_ID] || record[DP_ACTOR] != header[H_ACTIVE] ||
        record[DP_PACKET_COUNT] != packets || record[DP_STEPS] != header[H_STEPS] ||
        record[DP_TURN] != header[H_TURN] || record[DP_STEP] != header[H_TURN_STEP] ||
        packets < 1 || packets > EVENTS || record[DP_COUNT] < 1 ||
        record[DP_COUNT] > DECLARATIONS || record[DP_CURSOR] < 0 ||
        record[DP_CURSOR] >= record[DP_COUNT] || record[DP_SOURCE] <= 0 ||
        record[DP_SOURCE] >= slots ||
        objects[record[DP_SOURCE] * OBJECT_WORDS + F_ZONE] != Z_BATTLEFIELD ||
        objects[record[DP_SOURCE] * OBJECT_WORDS + F_INCARNATION] != record[DP_INCARNATION]) {
        return false;
    }
    for (int packet = 0; packet < packets; ++packet) {
        const int *event = events + packet * EVENT_WORDS;
        for (int word = 0; word < DP_PACKET_WORDS; ++word) {
            if (record[DP_ENVELOPE_0 + packet * DP_PACKET_WORDS + word] !=
                policy_damage_packet_word(event, word)) {
                return false;
            }
        }
        int source = event[E_SUBJECT];
        if (source <= 0 || source >= slots ||
            objects[source * OBJECT_WORDS + F_ZONE] != Z_BATTLEFIELD ||
            objects[source * OBJECT_WORDS + F_INCARNATION] != event[E_INCARNATION]) {
            return false;
        }
        int recipient = event[E_RECIPIENT];
        if (recipient && (recipient <= 0 || recipient >= slots ||
                             objects[recipient * OBJECT_WORDS + F_ZONE] != Z_BATTLEFIELD ||
                             objects[recipient * OBJECT_WORDS + F_INCARNATION] !=
                                 event[E_RECIPIENT_INCARNATION])) {
            return false;
        }
    }
    return true;
}
static_assert(DP_WORDS <= POLICY_RECORD_WORDS, "Damage prefix exceeds existing records arena");
