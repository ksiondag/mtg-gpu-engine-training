// CR 722.3c: the designation belongs to one permanent lifetime, not its card.
// Reciprocal lifetime links prevent old copies gaining a new preparation's permission.
__device__ int prepared_source(const int *objects, const int *turn_objects, int slot, int slots) {
    if (slot <= 0 || slot >= slots) {
        return 0;
    }
    const int *copy = objects + slot * OBJECT_WORDS;
    const int *link = turn_objects + slot * TURN_OBJECT_WORDS;
    int source = link[TO_PREPARATION_PARTNER];
    if (copy[F_ZONE] != Z_EXILE || copy[F_SPELL_COPY] != COPY_KIND_CARD ||
        link[TO_PREPARATION_LIFETIME] != copy[F_INCARNATION] || source <= 0 || source >= slots) {
        return 0;
    }
    const int *permanent = objects + source * OBJECT_WORDS;
    const int *designation = turn_objects + source * TURN_OBJECT_WORDS;
    return permanent[F_ZONE] == Z_BATTLEFIELD &&
                   permanent[F_INCARNATION] == link[TO_PREPARATION_PARTNER_LIFETIME] &&
                   designation[TO_PREPARATION_LIFETIME] == permanent[F_INCARNATION] &&
                   designation[TO_PREPARATION_PARTNER] == slot &&
                   designation[TO_PREPARATION_PARTNER_LIFETIME] == copy[F_INCARNATION]
               ? source
               : 0;
}

__device__ bool object_ceases_at_sba(
    const int *objects, const int *turn_objects, int slot, int slots) {
    const int *object = objects + slot * OBJECT_WORDS;
    int zone = object[F_ZONE];
    if (zone == Z_VOID) {
        return false;
    }
    // Preserve the existing token boundary. A copy of a card is not a token.
    if (object[F_TOKEN] > 0 && zone != Z_BATTLEFIELD) {
        return true;
    }
    if (object[F_SPELL_COPY] == COPY_KIND_SPELL) {
        return zone != Z_STACK;
    }
    if (object[F_SPELL_COPY] == COPY_KIND_CARD) {
        return zone != Z_STACK && zone != Z_BATTLEFIELD &&
               !prepared_source(objects, turn_objects, slot, slots);
    }
    // -1 is an unknown imported fact, never evidence that this is a copy.
    return false;
}
